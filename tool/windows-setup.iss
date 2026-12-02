[Setup]
#ifdef UpgradeTest
AppId={{48B93D11-B2F1-4F6B-B77D-E6F5488ABEC4}
SetupMutex=XianZhun-Upgrade-Fixture-48B93D11
#else
AppId={{865C3A31-45B2-43D4-91A7-B00FECC47728}
SetupMutex=XianZhun-Installer-865C3A31
#endif
AppName={cm:DisplayName}
AppVersion={#DisplayVersion}
AppPublisher=Music-Practice-Partner
DefaultDirName={localappdata}\Programs\XianZhun
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
DisableDirPage=yes
DisableProgramGroupPage=yes
UninstallDisplayIcon={app}\Music-Practice-Partner.exe
CloseApplications=yes
RestartApplications=no
OutputDir={#ReleaseDir}
OutputBaseFilename=Music-Practice-Partner-Windows-x64-Setup
VersionInfoVersion={#NumericVersion}
Compression=lzma2/fast
SolidCompression=yes
WizardStyle=modern

[Languages]
Name: "zh"; MessagesFile: "compiler:Languages\ChineseSimplified.isl"
Name: "en"; MessagesFile: "compiler:Default.isl"

[CustomMessages]
zh.DisplayName=琴搭子
en.DisplayName=Music-Practice-Partner

[Files]
Source: "windows-legacy-files.txt"; Flags: dontcopy
Source: "{#Payload}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

#ifndef UpgradeTest
[Icons]
Name: "{userprograms}\{cm:DisplayName}"; Filename: "{app}\Music-Practice-Partner.exe"; WorkingDir: "{app}"
Name: "{userdesktop}\{cm:DisplayName}"; Filename: "{app}\Music-Practice-Partner.exe"; WorkingDir: "{app}"

[InstallDelete]
Type: files; Name: "{userprograms}\弦准.lnk"
Type: files; Name: "{userdesktop}\弦准.lnk"

[Run]
Filename: "{app}\Music-Practice-Partner.exe"; Description: "{cm:LaunchProgram,{cm:DisplayName}}"; Flags: postinstall nowait skipifsilent
#endif

[Code]
var
  PreviousFiles: TArrayOfString;
  PortableDirs: TStringList;
  PortablePage: TWizardPage;
  PortableEdit: TNewEdit;

function Attributes(Path: String): Cardinal;
  external 'GetFileAttributesW@kernel32.dll stdcall';

function SafePath(const Root, Rel: String): Boolean;
var S: String; I: Integer; Attr: Cardinal;
begin
  Result := False;
  if (Rel = '') or (Rel[1] = '\') or (Pos(':', Rel) > 0) or
     (Pos('/', Rel) > 0) or (Pos('..', Rel) > 0) then Exit;
  S := AddBackslash(Root) + Rel;
  for I := Length(S) downto Length(Root) do
    if (I = Length(S)) or (I = Length(Root)) or (S[I+1] = '\') then begin
      Attr := Attributes(Copy(S, 1, I));
      if (Attr <> $FFFFFFFF) and ((Attr and $400) <> 0) then Exit;
    end;
  Result := True;
end;

procedure ChoosePortable(Sender: TObject);
var Dir: String;
begin
  Dir := PortableEdit.Text;
  if BrowseForFolder('选择原便携版的程序文件夹', Dir, False) then
    PortableEdit.Text := Dir;
end;

procedure InitializeWizard;
var Button: TNewButton; Info: TNewStaticText;
begin
  PortableDirs := TStringList.Create;
  PortablePage := CreateCustomPage(wpWelcome, '接替旧版便携程序', '如果之前使用弦准或琴搭子的便携版，可选择原目录。');
  Info := TNewStaticText.Create(PortablePage);
  Info.Parent := PortablePage.Surface; Info.AutoSize := False; Info.WordWrap := True;
  Info.Width := PortablePage.SurfaceWidth; Info.Height := ScaleY(54);
  Info.Caption := '安装器会识别同目录下较旧的 Windows-x64 解包版。如果旧程序放在其他地方，可以在此选择。原目录中自行保存的乐谱会保留。首次安装可直接继续。';
  PortableEdit := TNewEdit.Create(PortablePage); PortableEdit.Parent := PortablePage.Surface;
  PortableEdit.Text := ExpandConstant('{param:FromPortable|}');
  PortableEdit.Top := ScaleY(60); PortableEdit.Width := PortablePage.SurfaceWidth - ScaleX(85);
  Button := TNewButton.Create(PortablePage); Button.Parent := PortablePage.Surface;
  Button.Left := PortableEdit.Width + ScaleX(9); Button.Top := PortableEdit.Top;
  Button.Width := ScaleX(76); Button.Caption := '选择文件夹'; Button.OnClick := @ChoosePortable;
end;

function ProgramFile(Dir: String): String;
begin
  Result := 'Music-Practice-Partner.exe';
  if not FileExists(AddBackslash(Dir) + Result) then Result := 'xianyin.exe';
end;

function IdentifyPortable(Dir: String): Boolean;
var Exe: String; Old, New: Int64; Shell, Folder, Item: Variant;
begin
  Result := False;
  if (Dir = '') or (CompareText(Dir, ExpandConstant('{app}')) = 0) then Exit;
  Exe := AddBackslash(Dir) + ProgramFile(Dir);
  if not SafePath(Dir, ProgramFile(Dir)) or not FileExists(Exe) or
     FileExists(AddBackslash(Dir) + 'unins000.exe') or
     not FileExists(AddBackslash(Dir) + 'xianyin_audio.dll') or
     not FileExists(AddBackslash(Dir) + 'data\icudtl.dat') then Exit;
  if not GetPackedVersion(Exe, Old) or not StrToVersion('{#NumericVersion}', New) or (Old >= New) then Exit;
  try
    Shell := CreateOleObject('Shell.Application'); Folder := Shell.NameSpace(Dir);
    Item := Folder.ParseName(ProgramFile(Dir));
    Result := (CompareText(Item.ExtendedProperty('System.Company'), 'cn.xianyin') = 0) and
              (CompareText(Item.ExtendedProperty('System.OriginalFileName'), ProgramFile(Dir)) = 0);
  except
    Log('Could not identify portable executable at ' + Exe);
  end;
end;

procedure FindPortables;
var Base, Dir: String; Rec: TFindRec;
begin
  PortableDirs.Clear;
  Base := ExpandConstant('{src}');
  if FindFirst(AddBackslash(Base) + 'Windows-x64*', Rec) then begin
    try
      repeat
        Dir := AddBackslash(Base) + Rec.Name;
        if ((Rec.Attributes and FILE_ATTRIBUTE_DIRECTORY) <> 0) and
           ((CompareText(Rec.Name, 'Windows-x64') = 0) or (Pos('windows-x64-', Lowercase(Rec.Name)) = 1)) and
           IdentifyPortable(Dir) then PortableDirs.Add(Dir);
      until not FindNext(Rec);
    finally FindClose(Rec); end;
  end;
  Dir := RemoveBackslashUnlessRoot(Trim(PortableEdit.Text));
  if IdentifyPortable(Dir) and (PortableDirs.IndexOf(Dir) < 0) then PortableDirs.Add(Dir);
end;

procedure RegisterExtraCloseApplicationsResources;
var I: Integer;
begin
  FindPortables;
  for I := 0 to PortableDirs.Count - 1 do
    RegisterExtraCloseApplicationsResource(AddBackslash(PortableDirs[I]) + ProgramFile(PortableDirs[I]));
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var OldVersion, NewVersion: Int64; Root: String;
begin
  Result := '';
  Root := ExpandConstant('{app}');
  if GetPackedVersion(AddBackslash(Root) + ProgramFile(Root), OldVersion) and
      StrToVersion('{#NumericVersion}', NewVersion) and (OldVersion > NewVersion) then begin
    Result := '此电脑已安装更新版本的琴搭子。';
    Exit;
  end;
  if (Trim(PortableEdit.Text) <> '') and not IdentifyPortable(RemoveBackslashUnlessRoot(Trim(PortableEdit.Text))) then begin
    Result := '请选择含有较旧版本琴搭子的便携目录，或留空继续安装。'; Exit;
  end;
  FindPortables;
  LoadStringsFromFile(AddBackslash(Root) + 'xianyin-payload.lst', PreviousFiles);
end;

procedure RemovePortable(const Root: String);
var Lines: TArrayOfString; HasManifest: Boolean; I: Integer; Rel, Path, Dir: String;
begin
  if not IdentifyPortable(Root) then Exit;
  HasManifest := FileExists(AddBackslash(Root) + 'xianyin-payload.lst');
  if HasManifest then begin
    if not LoadStringsFromFile(AddBackslash(Root) + 'xianyin-payload.lst', Lines) then Exit;
  end else begin
    if not LoadStringsFromFile(ExpandConstant('{tmp}\windows-legacy-files.txt'), Lines) then Exit;
  end;
  for I := 0 to GetArrayLength(Lines)-1 do begin
    if HasManifest then Rel := Copy(Lines[I], 66, MaxInt) else Rel := Lines[I];
    if not SafePath(Root, Rel) then Continue;
    Path := AddBackslash(Root) + Rel;
    if FileExists(Path) then begin
      if HasManifest and (CompareText(GetSHA256OfFile(Path), Copy(Lines[I], 1, 64)) <> 0) then Continue;
      if not DeleteFile(Path) then RaiseException('关闭旧版琴搭子后请重试 ' + Path);
      Dir := ExtractFileDir(Path);
      while (Length(Dir) > Length(Root)) and RemoveDir(Dir) do Dir := ExtractFileDir(Dir);
    end;
  end;
  if HasManifest then DeleteFile(AddBackslash(Root) + 'xianyin-payload.lst');
  RemoveDir(Root);
end;

procedure CurStepChanged(Step: TSetupStep);
var Root, Rel, Path, Dir: String; I: Integer; Current: TArrayOfString;
    Names: TStringList;
begin
  if Step <> ssPostInstall then Exit;
  if PortableDirs.Count > 0 then begin
    ExtractTemporaryFile('windows-legacy-files.txt');
    for I := 0 to PortableDirs.Count-1 do RemovePortable(PortableDirs[I]);
  end;
  if GetArrayLength(PreviousFiles) = 0 then Exit;
  Root := ExpandConstant('{app}');
  if not LoadStringsFromFile(AddBackslash(Root) + 'xianyin-payload.lst', Current) then Exit;
  Names := TStringList.Create;
  try
    Names.Sorted := True;
    for I := 0 to GetArrayLength(Current) - 1 do
      Names.Add(Copy(Current[I], 66, MaxInt));
    for I := 0 to GetArrayLength(PreviousFiles) - 1 do begin
      Rel := Copy(PreviousFiles[I], 66, MaxInt);
      if SafePath(Root, Rel) and (Names.IndexOf(Rel) = -1) then begin
        Path := AddBackslash(Root) + Rel;
        if FileExists(Path) and (CompareText(GetSHA256OfFile(Path), Copy(PreviousFiles[I], 1, 64)) = 0) then begin
          if not DeleteFile(Path) then RaiseException('旧版文件仍在使用 ' + Rel);
          Dir := ExtractFileDir(Path);
          while (Length(Dir) > Length(Root)) and RemoveDir(Dir) do Dir := ExtractFileDir(Dir);
        end;
      end;
    end;
  finally
    Names.Free;
  end;
end;
