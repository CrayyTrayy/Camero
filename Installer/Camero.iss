[Setup]
SetupIconFile=..\Windows\Camero.ico
AppId=CameroStudioDesktop
AppName=Camero Studio
AppVersion=1.0.11
DefaultDirName={autopf}\Camero
DefaultGroupName=Camero Studio
OutputDir=..\release
OutputBaseFilename=Camero-Setup-x64
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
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
Source: "..\out-winui\*"; DestDir: "{app}"; Excludes: "CameroCamera.dll,*.pdb,Studio-*.png,ui-check.txt"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "..\out-winui\CameroCamera.dll"; DestDir: "{app}"; Flags: ignoreversion regserver
Source: "..\Native\*LICENSE*"; DestDir: "{app}\Licenses"; Flags: ignoreversion
Source: "..\README-UA.md"; DestDir: "{app}"; Flags: ignoreversion

[InstallDelete]
Type: files; Name: "{group}\Camero Wi-Fi.lnk"

[Icons]
Name: "{group}\Camero Studio"; Filename: "{app}\Camero.exe"; WorkingDir: "{app}"
Name: "{group}\{cm:UninstallProgram,Camero Studio}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\Camero Studio"; Filename: "{app}\Camero.exe"; WorkingDir: "{app}"; Tasks: desktopicon
[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; Flags: unchecked
Name: "micsetup"; Description: "Відкрити налаштування віртуального мікрофона VB-CABLE після запуску Camero"; Flags: unchecked
[Run]
Filename: "{app}\Camero.exe"; Parameters: "--mic-setup"; Tasks: micsetup; Flags: nowait skipifsilent runasoriginaluser
Filename: "{app}\Camero.exe"; Tasks: not micsetup; Description: "{cm:LaunchProgram,Camero Studio}"; Flags: nowait postinstall skipifsilent runasoriginaluser

