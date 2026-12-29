#!/bin/sh
# Builds Minora.exe on macOS, Linux or Windows (MSYS2).
# Needs: nasm, and the mingw-w64 binutils (windres + ld) and its Win32 import
# libraries. No C compiler or C runtime is involved: gcc below is only used
# as a convenient front end to the linker.
#   macOS:  brew install nasm mingw-w64
#   Ubuntu: sudo apt install nasm mingw-w64
#   MSYS2:  pacman -S nasm mingw-w64-x86_64-gcc
set -eu
cd "$(dirname "$0")"

if command -v x86_64-w64-mingw32-windres >/dev/null 2>&1; then
  P=x86_64-w64-mingw32-
else
  P=   # MSYS2 / native mingw: tools have no prefix
fi

mkdir -p build
nasm -f win64 -o build/minora.obj minora.asm
"${P}windres" -I . -I ../assets -O coff -i minora.rc -o build/resources.o
"${P}gcc" -nostdlib -nostartfiles -s \
  -Wl,--entry,start -Wl,--subsystem,windows \
  -Wl,--dynamicbase -Wl,--nxcompat -Wl,--high-entropy-va \
  -o Minora.exe build/minora.obj build/resources.o \
  -lkernel32 -luser32 -lgdi32 -lshell32 -lshlwapi -ladvapi32 -lole32 \
  -ldwmapi -lgdiplus -lruntimeobject

# MinoraStart.exe: the Store package's tiny sign-in starter (start.asm)
nasm -f win64 -o build/start.obj start.asm
"${P}gcc" -nostdlib -nostartfiles -s \
  -Wl,--entry,start -Wl,--subsystem,windows \
  -Wl,--dynamicbase -Wl,--nxcompat -Wl,--high-entropy-va \
  -o MinoraStart.exe build/start.obj -lkernel32

ls -l Minora.exe MinoraStart.exe
