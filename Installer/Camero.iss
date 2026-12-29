[Setup]
SetupIconFile=..\Windows\Camero.ico
AppId=CameroStudioDesktop
AppMutex=Local\Camero.Studio.3d4419d6
AppName=Camero Studio
AppVersion=1.0.14
DefaultDirName={autopf}\Camero
DefaultGroupName=Camero Studio
OutputDir=..\release
OutputBaseFilename=Camero-Setup-x64-UsbDk
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
PrivilegesRequired=admin
WizardStyle=modern
SetupLogging=yes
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
Source: "..\tools\aoa\UsbDk_1.0.22_x64.msi"; Flags: dontcopy
Source: "UsbDk-LICENSE.txt"; DestDir: "{app}\Licenses"; Flags: ignoreversion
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
Name: "usbdk"; Description: "Android через USB — встановити системний драйвер UsbDk x64 (може знадобитися перезавантаження)"; Flags: unchecked; Check: OfferUsbDk
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; Flags: unchecked
Name: "micsetup"; Description: "Відкрити налаштування віртуального мікрофона VB-CABLE після запуску Camero"; Flags: unchecked
[Run]
Filename: "{app}\Camero.exe"; Parameters: "--mic-setup"; Tasks: micsetup; Flags: nowait skipifsilent runasoriginaluser
Filename: "{app}\Camero.exe"; Tasks: not micsetup; Description: "{cm:LaunchProgram,Camero Studio}"; Flags: nowait postinstall skipifsilent runasoriginaluser


[Code]
var
  DriverRestart: Boolean;

function OfferUsbDk: Boolean;
begin
  Result := IsX64 and not (RegKeyExists(HKLM64, 'SYSTEM\CurrentControlSet\Services\UsbDk'));
end;

procedure CurStepChanged(CurStep: TSetupStep);
var
  Code: Integer;
  Path: String;
begin
  if CurStep <> ssPostInstall then Exit;
  if not WizardIsTaskSelected('usbdk') or not OfferUsbDk then Exit;
  ExtractTemporaryFile('UsbDk_1.0.22_x64.msi');
  Path := ExpandConstant('{tmp}\UsbDk_1.0.22_x64.msi');
  if CompareText(GetSHA256OfFile(Path), '91F6F695E1E13C656024E6D3B55620BF08D8835EF05EE0496935BA6BB62466A5') <> 0 then
    RaiseException('Помилка перевірки UsbDk.');
  WizardForm.StatusLabel.Caption := 'Встановлення драйвера Android USB…';
  if Exec(ExpandConstant('{sys}\msiexec.exe'), '/i "' + Path + '" /passive /norestart /L*v "' + ExpandConstant('{log}') + '.usbdk.log"', '', SW_SHOW, ewWaitUntilTerminated, Code) then
  begin
    if Code = 0 then Exit;
    if (Code = 3010) or (Code = 1641) then begin DriverRestart := True; Exit; end;
  end;
  Log('UsbDk error ' + IntToStr(Code));
  SuppressibleMsgBox('Camero встановлено. Не вдалося встановити UsbDk (код ' + IntToStr(Code) + '). Повторіть встановлення для Android USB або використовуйте Wi-Fi.', mbError, MB_OK, IDOK);
end;

function NeedRestart: Boolean;
begin
  Result := DriverRestart;
end;
