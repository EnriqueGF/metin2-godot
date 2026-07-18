@echo off
setlocal

if not defined GRANNY_ROOT set "GRANNY_ROOT=C:\work\client\extern"
if not defined GRANNY_DLL set "GRANNY_DLL=C:\work\client\bin\granny2.dll"

where cl.exe >nul 2>nul
if errorlevel 1 (
    echo ERROR: cl.exe is not available. Run this from an x86 VS Developer Command Prompt.
    exit /b 1
)

if not exist "%GRANNY_ROOT%\include\granny\granny24.h" (
    echo ERROR: granny24.h not found below GRANNY_ROOT=%GRANNY_ROOT%
    exit /b 1
)
if not exist "%GRANNY_ROOT%\lib\granny24.lib" (
    echo ERROR: granny24.lib not found below GRANNY_ROOT=%GRANNY_ROOT%
    exit /b 1
)
if not exist "%GRANNY_DLL%" (
    echo ERROR: granny2.dll not found at GRANNY_DLL=%GRANNY_DLL%
    exit /b 1
)

if not exist build mkdir build

cl.exe /nologo /EHsc /std:c++17 /W4 /permissive- /D__GRANNY_VERSION__=4 ^
    /I"%GRANNY_ROOT%\include\granny" gr2_extract.cpp ^
    /Fo:"build\gr2_extract.obj" /Fe:"build\gr2_extract.exe" ^
    /link /LIBPATH:"%GRANNY_ROOT%\lib" granny24.lib /MACHINE:X86
if errorlevel 1 exit /b 1

copy /Y "%GRANNY_DLL%" "build\granny2.dll" >nul
if errorlevel 1 exit /b 1

echo Built build\gr2_extract.exe and staged build\granny2.dll
exit /b 0
