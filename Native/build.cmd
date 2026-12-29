@echo off
setlocal
cd /d "%~dp0"
cl.exe /nologo /O2 /MT /LD /EHsc /std:c++17 /I..\tools\ffmpeg\build\native\include Decoder.cpp /link /nodefaultlib:oldnames.lib /out:CameroDecode.dll /libpath:..\tools\ffmpeg\build\native\win\x64\lib avcodec.lib avutil.lib
if errorlevel 1 exit /b 1
cd src
cl.exe /nologo /MP4 /O2 /MT /LD /EHsc /std:c++17 /DUNICODE /D_UNICODE /DWIN32 /DNDEBUG /D_CRT_SECURE_NO_WARNINGS /I. /Ibaseclasses baseclasses\*.cpp softcamcore\*.cpp softcam\softcam.cpp /link /nodefaultlib:oldnames.lib /def:softcam\softcam.def /out:..\CameroCamera.dll winmm.lib strmiids.lib user32.lib gdi32.lib advapi32.lib ole32.lib oleaut32.lib uuid.lib shell32.lib
exit /b %errorlevel%

