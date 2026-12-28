[Setup]
AppId=CameroStudioDesktop
AppName=Camero Studio
AppVersion=0.3.0
DefaultDirName={autopf}\Camero
DefaultGroupName=Camero Studio
OutputDir=..\release
OutputBaseFilename=Camero-Setup-x64
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
PrivilegesRequired=admin
WizardStyle=modern
Compression=lzma2/fast
SolidCompression=yes
UninstallDisplayIcon={app}\Camero.exe
DisableProgramGroupPage=yes
CloseApplications=yes
RestartApplications=no

[Languages]
Name: "uk"; MessagesFile: "compiler:Languages\Ukrainian.isl"
Name: "en"; MessagesFile: "compiler:Default.isl"

[Files]
Source: "..\out\Camero.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\Native\CameroDecode.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\Native\CameroCamera.dll"; DestDir: "{app}"; Flags: ignoreversion regserver
Source: "..\Native\*LICENSE*"; DestDir: "{app}\Licenses"; Flags: ignoreversion
Source: "..\README-UA.md"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{group}\Camero Wi-Fi"; Filename: "{app}\Camero.exe"; Parameters: "--web"; WorkingDir: "{app}"
Name: "{group}\Camero Studio"; Filename: "{app}\Camero.exe"; WorkingDir: "{app}"
Name: "{group}\{cm:UninstallProgram,Camero Studio}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\Camero Studio"; Filename: "{app}\Camero.exe"; WorkingDir: "{app}"; Tasks: desktopicon
[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; Flags: unchecked
[Run]
Filename: "{app}\Camero.exe"; Description: "{cm:LaunchProgram,Camero Studio}"; Flags: nowait postinstall skipifsilent runasoriginaluser
