@echo off
rem Builds Minora.exe on Windows.
rem Needs nasm and mingw-w64 (windres, gcc as the linker front end) on PATH,
rem e.g. from MSYS2:  pacman -S nasm mingw-w64-x86_64-gcc
setlocal
cd /d "%~dp0"
if not exist build mkdir build
nasm -f win64 -o build\minora.obj minora.asm || goto :fail
windres -I . -I ..\assets -O coff -i minora.rc -o build\resources.o || goto :fail
gcc -nostdlib -nostartfiles -s -Wl,--entry,start -Wl,--subsystem,windows ^
  -Wl,--dynamicbase -Wl,--nxcompat -Wl,--high-entropy-va ^
  -o Minora.exe build\minora.obj build\resources.o ^
  -lkernel32 -luser32 -lgdi32 -lshell32 -lshlwapi -ladvapi32 -lole32 ^
  -ldwmapi -lgdiplus -lruntimeobject || goto :fail
nasm -f win64 -o build\start.obj start.asm || goto :fail
gcc -nostdlib -nostartfiles -s -Wl,--entry,start -Wl,--subsystem,windows ^
  -Wl,--dynamicbase -Wl,--nxcompat -Wl,--high-entropy-va ^
  -o MinoraStart.exe build\start.obj -lkernel32 || goto :fail
echo Built Minora.exe and MinoraStart.exe
exit /b 0
:fail
echo Build failed.
exit /b 1
