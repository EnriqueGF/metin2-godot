@echo off
setlocal EnableExtensions

set "BATCH_DIR=C:\gr2-character"
set "VSDEVCMD=C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools\Common7\Tools\VsDevCmd.bat"

call "%VSDEVCMD%" -arch=x86 -host_arch=x64
if errorlevel 1 exit /b %errorlevel%

cd /d "%BATCH_DIR%"
cl.exe /nologo /EHsc /std:c++17 /W4 /permissive- /D__GRANNY_VERSION__=4 /I"%BATCH_DIR%\include" /Fe:"%BATCH_DIR%\gr2_extract_character.exe" "%BATCH_DIR%\gr2_extract_character.cpp" /link /LIBPATH:"%BATCH_DIR%\lib" granny24.lib /MACHINE:X86 > "%BATCH_DIR%\build.log" 2>&1
exit /b %errorlevel%
