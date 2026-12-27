; Builds BlunderGameControl-Setup.exe with Inno Setup:  iscc /DVersion=1.2.0 installer\setup.iss
#ifndef Version
  #define Version "0.0.0"
#endif
#define App "Blunder Game Control"
#define PS "{sys}\WindowsPowerShell\v1.0\powershell.exe"
[Setup]
AppId={{6E0B7C52-3A5D-4E0C-9B1F-8C5E2D7A41B6}
AppName={#App}
AppVersion={#Version}
AppPublisher=Gdub
AppPublisherURL=https://github.com/Kuldren-source/blunder-game-control
DefaultDirName={localappdata}\Programs\BlunderGameControl
DisableDirPage=yes
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
WizardStyle=modern
SetupIconFile=..\Panel\panel.ico
UninstallDisplayIcon={app}\Panel\panel.ico
OutputDir=..\out
OutputBaseFilename=BlunderGameControl-Setup
Compression=lzma2
SolidCompression=yes
CloseApplications=no
[Files]
Source: "..\Panel\*"; DestDir: "{app}\Panel"; Flags: ignoreversion
Source: "..\Start-Panel.bat"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\Enable-*.bat"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\LICENSE"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\README.md"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\CHANGELOG.md"; DestDir: "{app}"; Flags: ignoreversion
[Tasks]
Name: "desktopicon"; Description: "Put an icon on the desktop"
Name: "startup"; Description: "Start with Windows, in the system tray (needed for schedules)"
[Icons]
Name: "{userprograms}\{#App}"; Filename: "{#PS}"; Parameters: "-NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File ""{app}\Panel\Open-Panel.ps1"""; IconFilename: "{app}\Panel\panel.ico"; Flags: runminimized
Name: "{userdesktop}\{#App}"; Filename: "{#PS}"; Parameters: "-NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File ""{app}\Panel\Open-Panel.ps1"""; IconFilename: "{app}\Panel\panel.ico"; Flags: runminimized; Tasks: desktopicon
Name: "{userstartup}\Start-Panel"; Filename: "{app}\Start-Panel.bat"; Parameters: "quiet"; WorkingDir: "{app}"; IconFilename: "{app}\Panel\panel.ico"; Flags: runminimized; Tasks: startup
[Run]
Filename: "{#PS}"; Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{app}\Panel\Get-SteamCMD.ps1"""; StatusMsg: "Getting SteamCMD, Valve's server installer. This can take a minute..."; Flags: runhidden
Filename: "{app}\Start-Panel.bat"; Description: "Open {#App}"; Flags: postinstall shellexec nowait runminimized skipifsilent
[UninstallRun]
Filename: "{#PS}"; Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{app}\Panel\Stop-BGC.ps1"""; Flags: runhidden; RunOnceId: "StopBGC"
[Code]
var Games: TInputDirWizardPage;
function GetDriveType(Root: String): Cardinal; external 'GetDriveTypeW@kernel32.dll stdcall';
function HasSettings: Boolean;
begin
  Result := FileExists(ExpandConstant('{localappdata}\Programs\BlunderGameControl\Panel\servers.json'));
end;
function RoomiestDrive: String;
var i: Integer; Root: String; Free, Total, Best: Int64;
begin
  Result := ExpandConstant('{sd}') + '\'; Best := 0;
  for i := Ord('C') to Ord('Z') do begin
    Root := Chr(i) + ':\';
    if GetDriveType(Root) = 3 then
      if GetSpaceOnDisk64(Root, Free, Total) then
        if Free > Best then begin Best := Free; Result := Root; end;
  end;
end;
function GamesDir: String;
begin
  Result := RemoveBackslashUnlessRoot(Trim(Games.Values[0]));
end;
procedure InitializeWizard;
begin
  Games := CreateInputDirPage(wpWelcome, 'Where should your game servers go?',
    'Pick a drive and folder with plenty of room. Each server can be 2 to 30 GB.',
    'BGC downloads every server into this folder. You can move them to another drive later from inside BGC.', False, 'GameServers');
  Games.Add('');
  Games.Values[0] := ExpandConstant('{param:GAMES|' + RoomiestDrive + 'GameServers}');
end;
function ShouldSkipPage(PageID: Integer): Boolean;
begin
  Result := (PageID = Games.ID) and HasSettings;       { an update keeps the folder it already has }
end;
function BadFolder(Dir: String): String;
var i: Integer; Free, Total: Int64;
begin
  Result := '';
  if (Length(Dir) < 4) or (Copy(Dir, 2, 2) <> ':\') then Result := 'Pick a folder on a drive in this PC, like D:\GameServers.'
  else if Length(Dir) > 100 then Result := 'That folder name is too long. Pick a shorter one.'
  else if GetDriveType(Copy(Dir, 1, 3)) <> 3 then Result := 'Pick a drive that is built into this PC. Network and removable drives can stop servers mid-game.'
  else if (Pos(Lowercase(ExpandConstant('{win}')), Lowercase(Dir)) = 1) or (Pos(Lowercase(ExpandConstant('{commonpf}')), Lowercase(Dir)) = 1) then Result := 'Windows protects that folder. Pick one like D:\GameServers.'
  else for i := 1 to Length(Dir) do if Pos(Dir[i], '%&|<>^!"*?') > 0 then Result := 'That folder has a character that start scripts cannot use. Letters, numbers, spaces and dashes are fine.';
  if Result = '' then if not ForceDirectories(Dir) then Result := 'Could not make that folder. Pick another one.';
end;
function NextButtonClick(CurPageID: Integer): Boolean;
var Why: String; Free, Total: Int64;
begin
  Result := True;
  if CurPageID <> Games.ID then exit;
  Why := BadFolder(GamesDir);
  if Why <> '' then begin SuppressibleMsgBox(Why, mbError, MB_OK, IDOK); Result := False; exit; end;
  if GetSpaceOnDisk64(Copy(GamesDir, 1, 3), Free, Total) then
    if Free < 10737418240 then
      Result := SuppressibleMsgBox('That drive has less than 10 GB free, which may not fit one server. Use it anyway?', mbConfirmation, MB_YESNO, IDYES) = IDYES;
end;
procedure CurStepChanged(CurStep: TSetupStep);
var L: TArrayOfString;
begin
  if (CurStep = ssPostInstall) and not HasSettings then begin
    SetArrayLength(L, 1); L[0] := GamesDir;
    SaveStringsToUTF8File(ExpandConstant('{app}\Panel\games-folder.txt'), L, False);
  end;
end;
procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var P: String; Code: Integer;
begin
  P := ExpandConstant('{app}\Panel\');
  if CurUninstallStep = usUninstall then begin
    if DirExists(ExpandConstant('{commonpf}\BlunderPanel')) or FileExists(P + 'phone-access.txt') then
      if not UninstallSilent then
        if MsgBox('You turned on traffic per game or phone access. Remove those from Windows too? Windows will ask for permission.', mbConfirmation, MB_YESNO) = IDYES then
          ShellExec('runas', ExpandConstant('{#PS}'), '-NoProfile -ExecutionPolicy Bypass -File "' + P + 'Remove-Extras.ps1"', '', SW_HIDE, ewWaitUntilTerminated, Code);
  end;
  if CurUninstallStep = usPostUninstall then
    if DirExists(P) then
      if SuppressibleMsgBox('Delete your BGC settings and history too?' + #13#10#13#10 + 'Your game servers and backups are never deleted.', mbConfirmation, MB_YESNO or MB_DEFBUTTON2, IDNO) = IDYES then
        DelTree(ExpandConstant('{app}'), True, True, True);
end;
