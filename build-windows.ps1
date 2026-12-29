param([switch]$UseCurrentCompiler,[string]$ISCC)
$ErrorActionPreference='Stop'
Set-Location $PSScriptRoot
if (!$UseCurrentCompiler){
    $vswhere="${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    $root=& $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
    if (!$root){throw 'Install the MSVC x64 compiler and Windows SDK'}
    & "$root\Common7\Tools\Launch-VsDevShell.ps1" -Arch amd64 -HostArch amd64 -SkipAutomaticLocation
}
$ff='tools/ffmpeg'
$package='tqklibrary.ffmpeg.lgpl2.native.win.x64'
$version='8.1.2.21'
New-Item -Type Directory tools -Force|Out-Null
if(!(Test-Path tools/ffmpeg.zip)){
    Invoke-WebRequest "https://api.nuget.org/v3-flatcontainer/$package/$version/$package.$version.nupkg" -OutFile tools/ffmpeg.zip
}
if((Get-FileHash tools/ffmpeg.zip).Hash -ne 'E95400D907AF1F9BD3B2A80E285033179C44A9320077439409E8BD441463EAFC'){throw 'Unexpected FFmpeg package'}
Expand-Archive tools/ffmpeg.zip $ff -Force
& .\Native\build.cmd
if($LASTEXITCODE){throw 'C++ failed'}
Push-Location Native
try {
    cl.exe /nologo /O2 /MT /EHsc /std:c++17 ../Tests/DirectShow.cpp /link /nodefaultlib:oldnames.lib ole32.lib strmiids.lib uuid.lib
    if($LASTEXITCODE){throw 'COM test compilation failed'}
    .\DirectShow.exe
    if($LASTEXITCODE){throw 'DirectShow verification failed'}
} finally {Pop-Location}
dotnet publish Windows/Camero.csproj -r win-x64 -c Release --self-contained -p:PublishSingleFile=false -o out-winui
if($LASTEXITCODE){throw 'Windows publish failed'}
$project=([xml](Get-Content Windows/Camero.csproj -Raw)).Project.PropertyGroup
$expected="$($project.Version).$($project.WindowsBuild)"
if([Reflection.AssemblyName]::GetAssemblyName((Resolve-Path out-winui/Camero.dll).Path).Version.ToString() -ne $expected){throw 'Incorrect Windows build number'}
$bin='Windows/bin/Release/net10.0-windows10.0.19041.0/win-x64'
Copy-Item "$bin/Camero.pri","$bin/App.xbf","$bin/MainWindow.xbf" out-winui -Force
Copy-Item Native/CameroCamera.dll,Native/CameroDecode.dll out-winui -Force
foreach($lib in 'avcodec-62','avutil-60','swresample-6'){
    Copy-Item "$ff/runtimes/win-x64/native/$lib.dll" out-winui -Force
}
Copy-Item "$ff/docs/LICENSE.txt" out-winui/FFmpeg-LICENSE.txt -Force
if (!(Test-Path out-winui/Camero.exe)){throw 'Missing WinUI binary'}
$usbArchive='tools/aoa/libusb.7z'
New-Item -ItemType Directory -Force tools/aoa|Out-Null
if(!(Test-Path $usbArchive)){
    Invoke-WebRequest 'https://github.com/libusb/libusb/releases/download/v1.0.29/libusb-1.0.29.7z' -OutFile $usbArchive
}
if((Get-FileHash $usbArchive).Hash -ne '964A38152CA9A104CD00EC8D2F0617B89CD814F9B635E29763C68563D951521D'){throw 'libusb checksum mismatch'}
tar -xf $usbArchive -C tools/aoa VS2022/MS64/dll/libusb-1.0.dll
if($LASTEXITCODE){throw 'libusb extraction failed'}
Copy-Item tools/aoa/VS2022/MS64/dll/libusb-1.0.dll out-winui -Force
$msi='tools/aoa/UsbDk_1.0.22_x64.msi'
if(!(Test-Path $msi)){
    Invoke-WebRequest 'https://github.com/daynix/UsbDk/releases/download/v1.00-22/UsbDk_1.0.22_x64.msi' -OutFile $msi
}
if((Get-FileHash $msi).Hash -ne '91F6F695E1E13C656024E6D3B55620BF08D8835EF05EE0496935BA6BB62466A5'){throw 'UsbDk checksum mismatch'}
if (!$ISCC) {
    $ISCC="$PSScriptRoot\tools\inno\tools\ISCC.exe"
    if(!(Test-Path $ISCC)){
        New-Item -Type Directory tools -Force | Out-Null
        Invoke-WebRequest 'https://api.nuget.org/v3-flatcontainer/tools.innosetup/6.7.3/tools.innosetup.6.7.3.nupkg' -OutFile tools/inno.zip
        if((Get-FileHash tools/inno.zip).Hash -ne 'F780898E402FF80612CC8D9FCB8C6E02932BD1CB4C900FFDAA31F9341CFB49F4'){throw 'Inno Setup download checksum mismatch'}
        Expand-Archive tools/inno.zip tools/inno -Force
    }
}
& $ISCC /Qp Installer/Camero.iss
if($LASTEXITCODE){throw 'Setup failed'}
Get-FileHash release/Camero-Setup-x64-UsbDk.exe
