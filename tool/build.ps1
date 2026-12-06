# The Windows Flutter 3.41 AOT snapshotter misreads non-ASCII absolute paths.
# Compile a fresh copy under an ASCII temp directory and deliver files back to this project.
param(
    [ValidateSet('All','Windows','Android')] [string]$Target = 'All',
    [switch]$Offline,
    [string]$TemporaryRoot = [IO.Path]::GetTempPath(),
    [string]$InnoCompiler,
    [string]$OutputDirectory,
    [switch]$KeepStage
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'windows-release.ps1')
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$stageParent = [IO.Path]::GetFullPath($TemporaryRoot)
if ($stageParent -match '[^\x00-\x7f]') { throw 'Use -TemporaryRoot with an ASCII-only directory.' }
$unique = 'xianyin-build-' + [guid]::NewGuid().ToString('N')
$stage = Join-Path $stageParent $unique
$dist = if ($OutputDirectory) { [IO.Path]::GetFullPath($OutputDirectory) } else { Join-Path $repo 'dist' }
New-Item -ItemType Directory -Path $stage,$dist -Force | Out-Null
function Run-Flutter([string[]]$Arguments) {
    & flutter @Arguments
    if ($LASTEXITCODE -ne 0) { throw "Flutter exited with code $LASTEXITCODE" }
}
Write-Host "Build workspace: $stage"
& robocopy $repo $stage /E /XD .git .work .dart_tool .gradle .kotlin .cxx .idea build dist ephemeral docs test tool /XF local.properties '*.iml' 'test*.jpg' /NFL /NDL /NJH /NJS /NP | Out-Null
if ($LASTEXITCODE -ge 8) { throw 'Failed to stage sources' }
Push-Location -LiteralPath $stage
$releaseLock = $null
try {
    $releaseLock = [IO.FileStream]::new((Join-Path $dist '.xianzhun-build.lock'), [IO.FileMode]::OpenOrCreate,
        [IO.FileAccess]::ReadWrite, [IO.FileShare]::None, 1024, [IO.FileOptions]::DeleteOnClose)
    if ($Offline) { Run-Flutter @('pub','get','--offline') } else { Run-Flutter @('pub','get') }
    if ($Target -ne 'Windows') {
        Run-Flutter @('build','apk','--release','--split-per-abi','--target-platform=android-arm64,android-x64','--no-pub')
        # Android only accepts an in-place update with the original signer.
        $sdk = $env:ANDROID_HOME
        if (!$sdk) { $sdk = Join-Path $env:LOCALAPPDATA 'Android\Sdk' }
        $tools = Get-ChildItem -LiteralPath (Join-Path $sdk 'build-tools') -Directory |
            Where-Object { $_.Name -match '^\d+\.\d+\.\d+$' } | Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1
        $signer = Join-Path $tools.FullName 'apksigner.bat'
        $aapt = Join-Path $tools.FullName 'aapt.exe'
        function Get-ApkIdentity([string]$Path) {
            Push-Location -LiteralPath ([IO.Path]::GetDirectoryName($Path))
            try {
                $badging = & $aapt dump badging ([IO.Path]::GetFileName($Path))
                $packageLine = ($badging -match '^package:')[0]
                if ($LASTEXITCODE -ne 0 -or $packageLine -notmatch "name='cn\.xianyin\.xianyin' versionCode='(\d+)' versionName='([^']+)'") {
                    throw "Invalid update identity: $Path"
                }
                return @{ Code = [long]$Matches[1]; Name = $Matches[2]; Abi = ($badging -match '^native-code:')[0] }
            } finally { Pop-Location }
        }
        foreach ($abi in @('arm64-v8a','x86_64')) {
            $apk = Join-Path $stage "build/app/outputs/flutter-apk/app-$abi-release.apk"
            $identity = Get-ApkIdentity $apk
            if ($identity.Abi -notlike "*'$abi'*") { throw "Wrong architecture: $abi" }
            $previous = Join-Path $dist "Music-Practice-Partner-Android-$abi.apk"
            if (!(Test-Path -LiteralPath $previous)) { $previous = Join-Path $dist "XianZhun-Android-$abi.apk" }
            if (Test-Path -LiteralPath $previous) {
                $old = Get-ApkIdentity $previous
                if ($identity.Code -lt $old.Code -or ($identity.Code -eq $old.Code -and $identity.Name -ne $old.Name)) {
                    throw "Increment the Android build number before publishing: $abi"
                }
            }
            $certificate = & $signer verify --print-certs $apk
            if ($LASTEXITCODE -ne 0 -or !($certificate -match 'SHA-256 digest: 028c055ce35bd8e1e92aa9bbbfa1b1e3c61945c8d8b9613a0fa7e650de56cec3$')) {
                throw "Android signing certificate differs from the installed releases: $abi"
            }
        }
        foreach ($abi in @('arm64-v8a','x86_64')) {
            $apk = Join-Path $stage "build/app/outputs/flutter-apk/app-$abi-release.apk"
            Copy-Item -LiteralPath $apk -Destination (Join-Path $dist "Music-Practice-Partner-Android-$abi.apk") -Force
        }
    }
    if ($Target -ne 'Android') {
        $iscc = Find-Inno $InnoCompiler
        Run-Flutter @('build','windows','--release','--no-pub')
        $output = Join-Path $stage 'build/windows/x64/runner/Release'
        $archive = Join-Path $dist 'Music-Practice-Partner-Windows-x64.zip'
        $builtArchive = Join-Path $stage 'Music-Practice-Partner-Windows-x64.zip'
        $version = (Select-String -LiteralPath (Join-Path $repo 'pubspec.yaml') -Pattern '^version:\s*(\d+\.\d+\.\d+)\+(\d+)').Matches[0]
        Write-PayloadManifest $output
        & $iscc /Qp "/DDisplayVersion=$($version.Groups[1].Value)" "/DNumericVersion=$($version.Groups[1].Value).$($version.Groups[2].Value)" "/DPayload=$output" "/DReleaseDir=$stage" (Join-Path $PSScriptRoot 'windows-setup.iss')
        if ($LASTEXITCODE -ne 0) { throw 'Windows setup compilation failed' }
        Compress-Archive -Path (Join-Path $output '*') -DestinationPath $builtArchive
        Publish-Portable $builtArchive $dist
        Copy-Item -LiteralPath $builtArchive -Destination $archive -Force
        Copy-Item -LiteralPath (Join-Path $stage 'Music-Practice-Partner-Windows-x64-Setup.exe') -Destination $dist -Force
    }
    Write-Host "Release files: $dist"
} finally {
    if ($releaseLock) { $releaseLock.Dispose() }
    Pop-Location
    if (!$KeepStage) {
        $actual = (Resolve-Path -LiteralPath $stage).Path
        $expected = [IO.Path]::GetFullPath((Join-Path $stageParent $unique))
        if ($actual -eq $expected -and (Split-Path $actual -Leaf) -eq $unique) {
            Remove-Item -LiteralPath $actual -Recurse -Force
        }
    }
}
