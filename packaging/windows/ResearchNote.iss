; ResearchNote Windows 安装包（Inno Setup 6）。CI 里用：ISCC /DAppVersion=1.4.1 /DBuildNumber=12 ResearchNote.iss
#ifndef AppVersion
  #define AppVersion "1.4.1"
#endif
#ifndef BuildNumber
  #define BuildNumber "0"
#endif

[Setup]
AppId={{8E3B6C41-2D7A-4F59-9B1E-5C0A7D2F4E86}
AppName=ResearchNote
AppVersion={#AppVersion}.{#BuildNumber}
AppVerName=ResearchNote {#AppVersion} (build {#BuildNumber})
AppPublisher=longjs404
DefaultDirName={localappdata}\Programs\ResearchNote
DisableProgramGroupPage=yes
DisableDirPage=auto
PrivilegesRequired=lowest
OutputDir=..\..\dist
OutputBaseFilename=ResearchNote-Setup-{#AppVersion}
SetupIconFile=..\..\app\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\ResearchNote.exe
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
CloseApplications=yes

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; Flags: unchecked

[Files]
Source: "..\..\app\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\ResearchNote"; Filename: "{app}\ResearchNote.exe"; AppUserModelID: "Longjs.ResearchNote"
Name: "{autodesktop}\ResearchNote"; Filename: "{app}\ResearchNote.exe"; Tasks: desktopicon; AppUserModelID: "Longjs.ResearchNote"

[Run]
Filename: "{app}\ResearchNote.exe"; Description: "Launch ResearchNote"; Flags: nowait postinstall skipifsilent
