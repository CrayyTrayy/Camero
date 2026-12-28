@echo off
setlocal
chcp 65001 >nul
set "CAMERO=%ProgramFiles%\Camero\Camero.exe"
if defined ProgramW6432 set "CAMERO=%ProgramW6432%\Camero\Camero.exe"
if not exist "%CAMERO%" set "CAMERO=%~dp0Portable\Camero.exe"
if not "%~1"=="" set "CAMERO=%~f1"
if not exist "%CAMERO%" (
 echo Camero.exe не знайдено. Спочатку встановіть Camero Studio.
 pause
 exit /b 1
)
echo Закрийте Camero на ПК. На телефоні відкрийте Camero та натисніть Підключити.
echo [1] USB   [2] Wi-Fi   [3] Обидва
choice /c 123 /n
set "selection=%errorlevel%"
if not "%selection%"=="2" "%CAMERO%" --devices
if not "%selection%"=="1" "%CAMERO%" --discover
echo Для перевірки відео відкрийте Camero Studio.
pause
