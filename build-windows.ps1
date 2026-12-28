param([switch]$UseCurrentCompiler,[string]$ISCC)
$ErrorActionPreference='Stop'
Set-Location $PSScriptRoot
if (!$UseCurrentCompiler){
    $vswhere="${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    $root=& $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
    if (!$root){throw 'Install the MSVC x64 compiler and Windows SDK'}
    & "$root\Common7\Tools\Launch-VsDevShell.ps1" -Arch amd64 -HostArch amd64 -SkipAutomaticLocation
}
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
$bin='Windows/bin/Release/net10.0-windows10.0.19041.0/win-x64'
Copy-Item "$bin/Camero.pri","$bin/App.xbf","$bin/MainWindow.xbf" out-winui -Force
Copy-Item Native/CameroCamera.dll,Native/CameroDecode.dll out-winui -Force
if (!(Test-Path out-winui/Camero.exe)){throw 'Missing WinUI binary'}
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
Get-FileHash release/Camero-Setup-x64.exe
