# Portable and installed releases share an inventory. Hashes identify obsolete
# binaries so a user's extra files can remain alongside the portable executable.
function Get-PayloadPath([string]$Root, [string]$Relative) {
    $base = [IO.Path]::GetFullPath($Root).TrimEnd('\')
    if ([IO.Path]::IsPathRooted($Relative) -or $Relative.Contains(':')) { throw "Unsafe payload path: $Relative" }
    $path = [IO.Path]::GetFullPath((Join-Path $base $Relative))
    if (!$path.StartsWith(($base + '\'), [StringComparison]::OrdinalIgnoreCase)) { throw "Outside package: $Relative" }
    for ($p = $path; $p.Length -ge $base.Length; $p = [IO.Path]::GetDirectoryName($p)) {
        if ((Test-Path -LiteralPath $p) -and ((Get-Item -Force -LiteralPath $p).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Package path contains a filesystem link: $p"
        }
    }
    return $path
}

function Write-PayloadManifest([string]$Root) {
    $lines = foreach ($file in Get-ChildItem -LiteralPath $Root -File -Recurse | Sort-Object FullName) {
        $rel = $file.FullName.Substring($Root.Length + 1)
        if ($rel -ne 'xianyin-payload.lst') {
            (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash + ' ' + $rel
        }
    }
    [IO.File]::WriteAllLines((Join-Path $Root 'xianyin-payload.lst'), [string[]]$lines, [Text.UTF8Encoding]::new($true))
}

function Read-PayloadManifest([string]$Root) {
    $list = @{}
    $manifest = Get-PayloadPath $Root 'xianyin-payload.lst'
    if (Test-Path -LiteralPath $manifest) {
        foreach ($row in [IO.File]::ReadAllLines($manifest)) {
            if ($row -notmatch '^([a-fA-F0-9]{64}) (.+)$') { throw "Invalid inventory in $Root" }
            $hash = $Matches[1]; $rel = $Matches[2]
            Get-PayloadPath $Root $rel | Out-Null
            $list[$rel] = $hash
        }
        $list['xianyin-payload.lst'] = ''
    } else {
        foreach ($rel in [IO.File]::ReadAllLines((Join-Path $PSScriptRoot 'windows-legacy-files.txt'))) { $list[$rel] = '' }
    }
    return $list
}

function Test-OwnedPayload([string]$Path, [string]$Hash) {
    return [IO.File]::Exists($Path) -and (!$Hash -or ((Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -eq $Hash))
}

function Remove-EmptyParents([string]$Root, [string]$File) {
    $dir = [IO.Path]::GetDirectoryName($File)
    while ($dir.StartsWith(($Root + '\'), [StringComparison]::OrdinalIgnoreCase)) {
        if (![IO.Directory]::Exists($dir) -or [IO.Directory]::GetFileSystemEntries($dir).Length) { break }
        [IO.Directory]::Delete($dir)
        $dir = [IO.Path]::GetDirectoryName($dir)
    }
}

function Publish-Portable([string]$Archive, [string]$Dist) {
    $distRoot = (Resolve-Path -LiteralPath $Dist).Path
    $portable = Get-PayloadPath $distRoot 'Windows-x64'
    $id = [guid]::NewGuid().ToString('N')
    $incoming = Get-PayloadPath $distRoot ('.incoming-' + $id)
    $backup = Get-PayloadPath $distRoot ('.previous-' + $id)
    $replaced = [Collections.Generic.List[string]]::new()
    $added = [Collections.Generic.List[string]]::new()
    $committed = $false
    try {
        Expand-Archive -LiteralPath $Archive -DestinationPath $incoming
        $new = Read-PayloadManifest $incoming
        if (!$new.ContainsKey('xianyin-payload.lst') -or !$new.ContainsKey('Music-Practice-Partner.exe')) { throw 'Incomplete Windows archive' }
        foreach ($rel in $new.Keys) {
            if (!(Test-OwnedPayload (Get-PayloadPath $incoming $rel) $new[$rel])) { throw "Invalid archive member: $rel" }
        }
        $older = @()
        foreach ($dir in Get-ChildItem -LiteralPath $distRoot -Directory) {
            if ($dir.Name -notmatch '^Windows-x64(?:-\d+\.\d+\.\d+(?:-\d+)?)?$') { continue }
            $dirPath = Get-PayloadPath $distRoot $dir.Name
            $exe = Get-PayloadPath $dirPath 'Music-Practice-Partner.exe'
            if (![IO.File]::Exists($exe)) { $exe = Get-PayloadPath $dirPath 'xianyin.exe' }
            if (![IO.File]::Exists($exe)) { continue }
            $info = [Diagnostics.FileVersionInfo]::GetVersionInfo($exe)
            if ($info.OriginalFilename -ne [IO.Path]::GetFileName($exe) -or $info.CompanyName -ne 'cn.xianyin') { throw "Unrecognized executable in $dirPath" }
            foreach ($p in @(Get-Process -Name ([IO.Path]::GetFileNameWithoutExtension($exe)) -ErrorAction SilentlyContinue | Where-Object Path -eq $exe)) {
                if (!$p.CloseMainWindow() -or !$p.WaitForExit(20000)) { throw "Please save and close the running score: $exe" }
            }
            if ($dirPath -ne $portable) { $older += $dirPath }
        }
        [IO.Directory]::CreateDirectory($portable) | Out-Null
        $prior = @{}
        if ([IO.File]::Exists((Get-PayloadPath $portable 'Music-Practice-Partner.exe')) -or
            [IO.File]::Exists((Get-PayloadPath $portable 'xianyin.exe'))) { $prior = Read-PayloadManifest $portable }
        foreach ($rel in $new.Keys) {
            if (!$prior.ContainsKey($rel) -and [IO.File]::Exists((Get-PayloadPath $portable $rel))) {
                throw "A user file occupies a required program path: $rel"
            }
        }
        try {
            foreach ($rel in @($new.Keys) + @($prior.Keys | Where-Object { !$new.ContainsKey($_) })) {
                $target = Get-PayloadPath $portable $rel
                if ($new.ContainsKey($rel) -and $new[$rel] -and $prior.ContainsKey($rel) -and
                    (Test-OwnedPayload $target $new[$rel])) { continue }
                if (!$new.ContainsKey($rel) -and !(Test-OwnedPayload $target $prior[$rel])) { continue }
                if ([IO.File]::Exists($target)) {
                    $hold = Get-PayloadPath $backup $rel
                    [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($hold)) | Out-Null
                    [IO.File]::Move($target, $hold)
                    $replaced.Add($rel)
                }
                if ($new.ContainsKey($rel)) {
                    [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target)) | Out-Null
                    [IO.File]::Move((Get-PayloadPath $incoming $rel), $target)
                    $added.Add($rel)
                } else { Remove-EmptyParents $portable $target }
            }
            $committed = $true
        } catch {
            foreach ($rel in $added) { [IO.File]::Delete((Get-PayloadPath $portable $rel)) }
            foreach ($rel in $replaced) {
                $path = Get-PayloadPath $portable $rel
                [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path)) | Out-Null
                [IO.File]::Move((Get-PayloadPath $backup $rel), $path)
            }
            $committed = $true  # rollback succeeded, the temporary backup is empty
            throw
        }
        foreach ($dir in $older) {
            $owned = Read-PayloadManifest $dir
            foreach ($rel in $owned.Keys) {
                $path = Get-PayloadPath $dir $rel
                if (Test-OwnedPayload $path $owned[$rel]) {
                    [IO.File]::Delete($path)
                    Remove-EmptyParents $dir $path
                }
            }
            if (![IO.Directory]::GetFileSystemEntries($dir).Length) { [IO.Directory]::Delete($dir) }
        }
    } finally {
        foreach ($target in @($incoming, $backup)) {
            if ($target -eq $backup -and !$committed) { continue }
            $checked = Get-PayloadPath $distRoot ([IO.Path]::GetFileName($target))
            if ($checked -eq $target -and (Test-Path -LiteralPath $checked)) {
                Remove-Item -LiteralPath $checked -Recurse -Force
            }
        }
    }
    Write-Host "Ready to open: $(Join-Path $portable 'Music-Practice-Partner.exe')"
}

function Find-Inno([string]$Requested) {
    $cmd = Get-Command ISCC.exe -ErrorAction SilentlyContinue
    foreach ($path in @($Requested, $env:XIANZHUN_ISCC, $cmd.Source,
        (Join-Path $PSScriptRoot '..\.work\inno-7\ISCC.exe'),
        "$env:LOCALAPPDATA\Programs\Inno Setup 7\ISCC.exe", "${env:ProgramFiles}\Inno Setup 7\ISCC.exe",
        "${env:ProgramFiles(x86)}\Inno Setup 7\ISCC.exe")) {
        if ($path -and [IO.File]::Exists($path)) { return (Resolve-Path -LiteralPath $path).Path }
    }
    throw 'Install Inno Setup (with ChineseSimplified.isl), or pass -InnoCompiler with the path to ISCC.exe.'
}
