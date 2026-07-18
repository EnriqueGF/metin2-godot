@echo off
setlocal EnableExtensions

set "SPIKE_DIR=C:\gr2-spike"
set "VSDEVCMD=C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools\Common7\Tools\VsDevCmd.bat"

call "%VSDEVCMD%" -arch=x86 -host_arch=x64
if errorlevel 1 exit /b %errorlevel%

cd /d "%SPIKE_DIR%"
cl.exe /nologo /EHsc /std:c++17 /W4 /permissive- /D__GRANNY_VERSION__=4 /I"%SPIKE_DIR%\include" /Fe:"%SPIKE_DIR%\gr2_extract.exe" "%SPIKE_DIR%\gr2_extract.cpp" /link /LIBPATH:"%SPIKE_DIR%\lib" granny24.lib /MACHINE:X86 > "%SPIKE_DIR%\build.log" 2>&1
if errorlevel 1 exit /b %errorlevel%

"%SPIKE_DIR%\gr2_extract.exe" "%SPIKE_DIR%\input.gr2" "%SPIKE_DIR%\output.obj" "%SPIKE_DIR%\output.json" "%SPIKE_DIR%\output.mtl" > "%SPIKE_DIR%\extractor.log" 2>&1
exit /b %errorlevel%
