@echo off
setlocal EnableExtensions

set "BATCH_DIR=C:\spt-batch"
set "VSDEVCMD=C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools\Common7\Tools\VsDevCmd.bat"

call "%VSDEVCMD%" -arch=x86 -host_arch=x64
if errorlevel 1 exit /b %errorlevel%

cd /d "%BATCH_DIR%"
cl.exe /nologo /EHsc /std:c++17 /W3 /permissive- /I"%BATCH_DIR%\include" /Fe:"%BATCH_DIR%\spt_extract.exe" "%BATCH_DIR%\spt_extract.cpp" /link /LIBPATH:"%BATCH_DIR%\lib" SpeedTreeRT.lib /MACHINE:X86 > "%BATCH_DIR%\build.log" 2>&1
exit /b %errorlevel%
