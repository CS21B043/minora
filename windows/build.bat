@echo off
rem Builds OpenTabs.exe on Windows.
rem Needs nasm and mingw-w64 (windres, gcc as the linker front end) on PATH,
rem e.g. from MSYS2:  pacman -S nasm mingw-w64-x86_64-gcc
setlocal
cd /d "%~dp0"
if not exist build mkdir build
nasm -f win64 -o build\opentabs.obj opentabs.asm || goto :fail
windres -I . -I ..\assets -O coff -i opentabs.rc -o build\resources.o || goto :fail
gcc -nostdlib -nostartfiles -s -Wl,--entry,start -Wl,--subsystem,windows ^
  -Wl,--dynamicbase -Wl,--nxcompat -Wl,--high-entropy-va ^
  -o OpenTabs.exe build\opentabs.obj build\resources.o ^
  -lkernel32 -luser32 -lgdi32 -lshell32 -lcomdlg32 -lcomctl32 -lole32 || goto :fail
echo Built OpenTabs.exe
exit /b 0
:fail
echo Build failed.
exit /b 1
