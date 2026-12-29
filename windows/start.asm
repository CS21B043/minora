; =============================================================================
;  MinoraStart.exe: the Microsoft Store package's startup task runs this at
;  sign-in. It starts "Minora.exe --signin" from its own folder and exits.
;  Minora.exe then opens every moment set to "when I sign in".
;
;  A separate, tiny program instead of a second copy of Minora.exe keeps the
;  Store package small. Started from inside the package, Minora.exe keeps the
;  package's identity, so it sees the same settings.
;  Built by windows/build.sh and windows\build.bat.
; =============================================================================

bits 64
default rel

%macro IMPORT 1-*
  %rep %0
    extern __imp_%1
    %define %1 [rel __imp_%1]
    %rotate 1
  %endrep
%endmacro

IMPORT GetModuleFileNameW, CreateProcessW, CloseHandle, ExitProcess

section .data
szExe:   dw __utf16__("Minora.exe"), 0
szArgs:  dw __utf16__('" --signin'), 0

section .bss
alignb 16
si_      resb 104                       ; STARTUPINFOW
pi_      resb 24                        ; PROCESS_INFORMATION
path     resw 1024
cmd      resw 1100

section .text
global start

start:
    sub  rsp, 104                       ; shadow space + 6 stack arguments
    xor  ecx, ecx
    lea  rdx, [path]
    mov  r8d, 1000
    call GetModuleFileNameW
    test eax, eax
    jz   .exit
    lea  rdi, [path]                    ; the folder: up to the last backslash
    lea  rsi, [rdi + rax*2]
.back:
    cmp  rsi, rdi
    jbe  .exit
    sub  rsi, 2
    cmp  word [rsi], '\'
    jne  .back
    add  rsi, 2
    lea  rdx, [szExe]                   ; ...\Minora.exe
.name:
    mov  ax, [rdx]
    mov  [rsi], ax
    add  rsi, 2
    add  rdx, 2
    test ax, ax
    jnz  .name

    lea  rdi, [cmd]                     ; "...\Minora.exe" --signin
    mov  word [rdi], '"'
    add  rdi, 2
    lea  rdx, [path]
.copy:
    mov  ax, [rdx]
    test ax, ax
    jz   .args
    mov  [rdi], ax
    add  rdi, 2
    add  rdx, 2
    jmp  .copy
.args:
    lea  rdx, [szArgs]
.arg:
    mov  ax, [rdx]
    mov  [rdi], ax
    add  rdi, 2
    add  rdx, 2
    test ax, ax
    jnz  .arg

    mov  dword [si_], 104
    lea  rcx, [path]
    lea  rdx, [cmd]
    xor  r8d, r8d
    xor  r9d, r9d
    mov  qword [rsp + 32], 0            ; bInheritHandles
    mov  qword [rsp + 40], 0            ; dwCreationFlags
    mov  qword [rsp + 48], 0            ; lpEnvironment
    mov  qword [rsp + 56], 0            ; lpCurrentDirectory
    lea  rax, [si_]
    mov  [rsp + 64], rax
    lea  rax, [pi_]
    mov  [rsp + 72], rax
    call CreateProcessW
    test eax, eax
    jz   .exit
    mov  rcx, [pi_]
    call CloseHandle
    mov  rcx, [pi_ + 8]
    call CloseHandle
.exit:
    xor  ecx, ecx
    call ExitProcess
