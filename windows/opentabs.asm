; =============================================================================
;  OpenTabs: open a list of URLs in the browser of your choice.
;
;  Pure x86-64 assembly (NASM) for Windows. No C runtime, no frameworks:
;  everything below talks to the Win32 API directly (kernel32, user32, gdi32,
;  shell32, comdlg32, comctl32, ole32).
;
;  Build:   windows/build.sh  (macOS / Linux / MSYS2: needs nasm + mingw-w64)
;           windows\build.bat (Windows: needs nasm + mingw-w64 on PATH)
;
;  Calling convention notes (Microsoft x64):
;    args 1-4 in rcx, rdx, r8, r9; args 5+ on the stack at [rsp+32], [rsp+40]...
;    the caller always reserves 32 bytes of "shadow space" at [rsp].
;    rsp must be 16-byte aligned at every call instruction.
;    rbx, rbp, rsi, rdi, r12-r15 are callee-saved; everything else is scratch.
; =============================================================================

bits 64
default rel

; ---------------------------------------------------------------------------
; Imports: `call Foo` becomes `call [rel __imp_Foo]` (the import-table slot)
; ---------------------------------------------------------------------------
%macro IMPORT 1-*
  %rep %0
    extern __imp_%1
    %define %1 [rel __imp_%1]
    %rotate 1
  %endrep
%endmacro

IMPORT ExitProcess, GetModuleHandleW, GetModuleFileNameW, GetProcessHeap
IMPORT HeapAlloc, HeapFree, CreateFileW, ReadFile, WriteFile, CloseHandle
IMPORT GetFileSizeEx, MultiByteToWideChar, WideCharToMultiByte, Sleep
IMPORT lstrcpynW, lstrcatW, GetPrivateProfileIntW, WritePrivateProfileStringW
IMPORT RegisterClassExW, CreateWindowExW, DefWindowProcW, ShowWindow
IMPORT UpdateWindow, GetMessageW, TranslateMessage, DispatchMessageW
IMPORT IsDialogMessageW, PostQuitMessage, DestroyWindow, SendMessageW
IMPORT MoveWindow, SetWindowTextW, GetWindowTextW, GetWindowTextLengthW
IMPORT LoadIconW, LoadImageW, LoadCursorW, GetSystemMetrics, GetDC, ReleaseDC
IMPORT SystemParametersInfoW, GetSysColor, GetSysColorBrush, GetKeyState
IMPORT SetFocus, GetFocus, wsprintfW
IMPORT GetDeviceCaps, CreateFontIndirectW, GetStockObject, SetBkColor
IMPORT SetTextColor
IMPORT ShellExecuteExW, DragAcceptFiles, DragQueryFileW, DragFinish
IMPORT GetOpenFileNameW, InitCommonControlsEx, CoInitializeEx

; ---------------------------------------------------------------------------
; Function frame helpers
;   FUNC n   saves every callee-saved register, reserves ARGS bytes for
;            outgoing call arguments plus n bytes of locals (n % 16 == 0),
;            and leaves rsp 16-byte aligned.
;   L(x)     address of local byte offset x
;   ARG5     5th incoming argument (1-4 arrive in registers)
; ---------------------------------------------------------------------------
%define ARGS 0x60                ; shadow space + room for 8 stack arguments
%define L(x) (rsp + ARGS + (x))
%define ARG5 (rbp + 48)

%macro FUNC 1
    push rbp
    mov  rbp, rsp
    push rbx
    push rsi
    push rdi
    push r12
    push r13
    push r14
    push r15
    sub  rsp, ARGS + %1 + 8
%endmacro

%macro ENDFUNC 0
    lea  rsp, [rbp - 56]
    pop  r15
    pop  r14
    pop  r13
    pop  r12
    pop  rdi
    pop  rsi
    pop  rbx
    pop  rbp
    ret
%endmacro

%macro WSTR 2+                   ; label, "text": NUL-terminated UTF-16
  %1: dw __utf16__(%2), 0
%endmacro

; ---------------------------------------------------------------------------
; Win32 constants
; ---------------------------------------------------------------------------
WM_DESTROY          equ 0x0002
WM_SIZE             equ 0x0005
WM_ACTIVATE         equ 0x0006
WM_SETFOCUS         equ 0x0007
WM_CLOSE            equ 0x0010
WM_GETMINMAXINFO    equ 0x0024
WM_SETFONT          equ 0x0030
WM_CREATE           equ 0x0001
WM_KEYDOWN          equ 0x0100
WM_COMMAND          equ 0x0111
WM_CTLCOLORSTATIC   equ 0x0138
WM_DROPFILES        equ 0x0233

EM_SETSEL           equ 0x00B1
EM_SETLIMITTEXT     equ 0x00C5
EM_SETMARGINS       equ 0x00D3
EN_CHANGE           equ 0x0300
CB_ADDSTRING        equ 0x0143
CB_GETCURSEL        equ 0x0147
CB_SETCURSEL        equ 0x014E

WS_CHILD            equ 0x40000000
WS_VISIBLE          equ 0x10000000
WS_TABSTOP          equ 0x00010000
WS_VSCROLL          equ 0x00200000
WS_HSCROLL          equ 0x00100000
WS_CLIPCHILDREN     equ 0x02000000
WS_OVERLAPPEDWINDOW equ 0x00CF0000
WS_EX_CLIENTEDGE    equ 0x00000200
WS_EX_CONTROLPARENT equ 0x00010000
ES_MULTILINE        equ 0x0004
ES_AUTOVSCROLL      equ 0x0040
ES_AUTOHSCROLL      equ 0x0080
ES_NOHIDESEL        equ 0x0100
ES_WANTRETURN       equ 0x1000
SS_NOPREFIX         equ 0x0080
SS_ENDELLIPSIS      equ 0x4000
CBS_DROPDOWNLIST    equ 0x0003
BS_DEFPUSHBUTTON    equ 0x0001
CW_USEDEFAULT       equ 0x80000000

CP_UTF8             equ 65001
GENERIC_READ        equ 0x80000000
GENERIC_WRITE       equ 0x40000000
OPEN_EXISTING       equ 3
CREATE_ALWAYS       equ 2
INVALID_HANDLE      equ -1

COLOR_WINDOW        equ 5
VK_RETURN           equ 0x0D
VK_CONTROL          equ 0x11

; control ids
IDOK                equ 1         ; "Open all" doubles as the default button
IDCANCEL            equ 2
ID_HINT             equ 100
ID_EDIT             equ 101
ID_BRLABEL          equ 102
ID_COMBO            equ 103
ID_LOAD             equ 104
ID_STATUS           equ 105

; ---------------------------------------------------------------------------
section .data
; ---------------------------------------------------------------------------
WSTR szClass,     "OpenTabsWindow"
WSTR szTitle,     "Open Multiple Tabs"
WSTR szStatic,    "STATIC"
WSTR szEdit,      "EDIT"
WSTR szCombo,     "COMBOBOX"
WSTR szButton,    "BUTTON"
WSTR szHint,      "One URL per line. Lines starting with # are skipped. Drop a .txt file here to load it."
WSTR szBrLabel,   "&Browser:"
WSTR szLoadBtn,   "&Load list..."
WSTR szOpenBtn,   "&Open all"
WSTR szEmpty,     ""
WSTR szUrlsFile,  "urls.txt"
WSTR szIniFile,   "OpenTabs.ini"
WSTR szIniSec,    "OpenTabs"
WSTR szIniKey,    "Browser"
WSTR szOpenVerb,  "open"
WSTR szHttps,     "https://"

WSTR szStLoaded,  "Loaded urls.txt. Pick a browser and click Open all (or press Ctrl+Enter)."
WSTR szStWelcome, "Type or paste URLs above, pick a browser, then click Open all (or press Ctrl+Enter)."
WSTR szStNothing, "There's nothing to open yet. Add some URLs above, one per line."
WSTR szStOpening, "Opening..."
WSTR szStReadErr, "Couldn't read that file."
WSTR fmtLoaded,   "Loaded %s."
WSTR fmtOpened1,  "Opened %d tab in %s."
WSTR fmtOpenedN,  "Opened %d tabs in %s."
WSTR fmtFailed,   "Couldn't start %s. Is it installed? Try another browser from the list."

; file-dialog filter: pairs of (label, pattern), double-NUL terminated
szFilter: dw __utf16__("Text files (*.txt)"), 0, __utf16__("*.txt"), 0
          dw __utf16__("All files (*.*)"), 0, __utf16__("*.*"), 0, 0

; browser table: display name, executable (0 = system default), short name
WSTR bnDefault,  "Default browser"
WSTR bnChrome,   "Google Chrome"
WSTR bnFirefox,  "Mozilla Firefox"
WSTR bnEdge,     "Microsoft Edge"
WSTR bnBrave,    "Brave"
WSTR bnOpera,    "Opera"
WSTR bnVivaldi,  "Vivaldi"
WSTR bxChrome,   "chrome.exe"
WSTR bxFirefox,  "firefox.exe"
WSTR bxEdge,     "msedge.exe"
WSTR bxBrave,    "brave.exe"
WSTR bxOpera,    "opera.exe"
WSTR bxVivaldi,  "vivaldi.exe"
WSTR bsDefault,  "your default browser"
WSTR bsChrome,   "Chrome"
WSTR bsFirefox,  "Firefox"
WSTR bsEdge,     "Edge"

align 8
browsers:
    dq bnDefault, 0,         bsDefault
    dq bnChrome,  bxChrome,  bsChrome
    dq bnFirefox, bxFirefox, bsFirefox
    dq bnEdge,    bxEdge,    bsEdge
    dq bnBrave,   bxBrave,   bnBrave
    dq bnOpera,   bxOpera,   bnOpera
    dq bnVivaldi, bxVivaldi, bnVivaldi
BROWSER_SIZE  equ 24
NBROWSERS     equ ($ - browsers) / BROWSER_SIZE

; ---------------------------------------------------------------------------
section .bss
; ---------------------------------------------------------------------------
alignb 16
hInst       resq 1
hHeap       resq 1
hFont       resq 1
hMain       resq 1
hHint       resq 1
hEdit       resq 1
hBrLabel    resq 1
hCombo      resq 1
hLoad       resq 1
hOpen       resq 1
hStatus     resq 1
hLastFocus  resq 1
dpi         resd 1
savedSel    resd 1
dirty       resb 1
statusErr   resb 1

alignb 16
wc          resb 80               ; WNDCLASSEXW
msg         resb 48               ; MSG
icc         resb 8                ; INITCOMMONCONTROLSEX
ncm         resb 504              ; NONCLIENTMETRICSW
alignb 16
sei         resb 112              ; SHELLEXECUTEINFOW
ofn         resb 152              ; OPENFILENAMEW
exePath     resw 1024
urlsPath    resw 1024
iniPath     resw 1024
pathBuf     resw 1024
statusBuf   resw 1024
selBuf      resw 4

; ---------------------------------------------------------------------------
section .text
; ---------------------------------------------------------------------------
global start

start:                                  ; process entry point (no CRT)
    sub  rsp, 40
    call main
    mov  ecx, eax
    call ExitProcess

; ---------------------------------------------------------------------------
; scale(ecx = value at 96 DPI) -> eax = value in pixels at the screen DPI
; leaf function: clobbers ecx, edx
; ---------------------------------------------------------------------------
scale:
    mov  eax, ecx
    imul eax, [dpi]
    add  eax, 48
    cdq
    mov  ecx, 96
    idiv ecx
    ret

; ---------------------------------------------------------------------------
; set_status(rcx = text, dl = 1 if error) -- tail-calls SetWindowTextW
; ---------------------------------------------------------------------------
set_status:
    mov  [statusErr], dl
    mov  rdx, rcx
    mov  rcx, [hStatus]
    jmp  SetWindowTextW

; ---------------------------------------------------------------------------
main:
    FUNC 0
    xor  ecx, ecx
    mov  edx, 6                         ; COINIT_APARTMENTTHREADED | DISABLE_OLE1DDE
    call CoInitializeEx

    mov  dword [icc], 8
    mov  dword [icc + 4], 0x40FF        ; standard + win95 control classes
    lea  rcx, [icc]
    call InitCommonControlsEx

    xor  ecx, ecx
    call GetModuleHandleW
    mov  [hInst], rax
    call GetProcessHeap
    mov  [hHeap], rax

    ; screen DPI, so the layout scales on high-DPI displays
    xor  ecx, ecx
    call GetDC
    mov  rbx, rax
    mov  rcx, rax
    mov  edx, 90                        ; LOGPIXELSY
    call GetDeviceCaps
    mov  [dpi], eax
    xor  ecx, ecx
    mov  rdx, rbx
    call ReleaseDC
    cmp  dword [dpi], 0
    jne  .dpi_ok
    mov  dword [dpi], 96
.dpi_ok:

    ; the system UI font (Segoe UI on modern Windows)
    mov  dword [ncm], 504
    mov  ecx, 0x29                      ; SPI_GETNONCLIENTMETRICS
    mov  edx, 504
    lea  r8, [ncm]
    xor  r9d, r9d
    call SystemParametersInfoW
    lea  rcx, [ncm + 408]               ; lfMessageFont
    call CreateFontIndirectW
    test rax, rax
    jnz  .font_ok
    mov  ecx, 17                        ; DEFAULT_GUI_FONT
    call GetStockObject
.font_ok:
    mov  [hFont], rax

    call init_paths

    ; window class
    mov  dword [wc], 80
    mov  dword [wc + 4], 3              ; CS_HREDRAW | CS_VREDRAW
    lea  rax, [WndProc]
    mov  [wc + 8], rax
    mov  rax, [hInst]
    mov  [wc + 24], rax
    mov  rcx, rax
    mov  edx, 1                         ; icon resource #1
    call LoadIconW
    mov  [wc + 32], rax
    mov  ecx, 49                        ; SM_CXSMICON
    call GetSystemMetrics
    mov  ebx, eax
    mov  ecx, 50                        ; SM_CYSMICON
    call GetSystemMetrics
    mov  [rsp + 32], eax
    mov  qword [rsp + 40], 0
    mov  rcx, [hInst]
    mov  edx, 1
    mov  r8d, 1                         ; IMAGE_ICON
    mov  r9d, ebx
    call LoadImageW
    mov  [wc + 72], rax
    xor  ecx, ecx
    mov  edx, 32512                     ; IDC_ARROW
    call LoadCursorW
    mov  [wc + 40], rax
    mov  qword [wc + 48], COLOR_WINDOW + 1
    lea  rax, [szClass]
    mov  [wc + 64], rax
    lea  rcx, [wc]
    call RegisterClassExW
    test eax, eax
    jz   .fail

    ; main window
    mov  ecx, 600
    call scale
    mov  r12d, eax
    mov  ecx, 480
    call scale
    mov  r13d, eax
    mov  ecx, WS_EX_CONTROLPARENT
    lea  rdx, [szClass]
    lea  r8, [szTitle]
    mov  r9d, WS_OVERLAPPEDWINDOW | WS_CLIPCHILDREN
    mov  dword [rsp + 32], CW_USEDEFAULT
    mov  dword [rsp + 40], CW_USEDEFAULT
    mov  [rsp + 48], r12
    mov  [rsp + 56], r13
    mov  qword [rsp + 64], 0
    mov  qword [rsp + 72], 0
    mov  rax, [hInst]
    mov  [rsp + 80], rax
    mov  qword [rsp + 88], 0
    call CreateWindowExW
    test rax, rax
    jz   .fail
    mov  [hMain], rax

    mov  rcx, rax
    mov  edx, 10                        ; SW_SHOWDEFAULT
    call ShowWindow
    mov  rcx, [hMain]
    call UpdateWindow

.loop:
    lea  rcx, [msg]
    xor  edx, edx
    xor  r8d, r8d
    xor  r9d, r9d
    call GetMessageW
    test eax, eax
    jz   .quit
    cmp  eax, -1
    je   .quit

    ; keyboard shortcuts: Ctrl+Enter = Open all, Ctrl+A = select all
    cmp  dword [msg + 8], WM_KEYDOWN
    jne  .dispatch
    mov  ecx, VK_CONTROL
    call GetKeyState
    test ax, 0x8000
    jz   .dispatch
    mov  rax, [msg + 16]
    cmp  rax, VK_RETURN
    je   .ctrl_enter
    cmp  rax, 'A'
    jne  .dispatch
    mov  rax, [msg]
    cmp  rax, [hEdit]
    jne  .dispatch
    mov  rcx, [hEdit]
    mov  edx, EM_SETSEL
    xor  r8d, r8d
    mov  r9, -1
    call SendMessageW
    jmp  .loop
.ctrl_enter:
    mov  rcx, [hMain]
    mov  edx, WM_COMMAND
    mov  r8d, IDOK
    xor  r9d, r9d
    call SendMessageW
    jmp  .loop

.dispatch:
    mov  rcx, [hMain]                   ; Tab / Alt+key / Enter navigation
    lea  rdx, [msg]
    call IsDialogMessageW
    test eax, eax
    jnz  .loop
    lea  rcx, [msg]
    call TranslateMessage
    lea  rcx, [msg]
    call DispatchMessageW
    jmp  .loop

.quit:
    mov  eax, [msg + 16]
    jmp  .done
.fail:
    mov  eax, 1
.done:
    ENDFUNC

; ---------------------------------------------------------------------------
; init_paths: urls.txt and OpenTabs.ini live next to the .exe (portable app)
; ---------------------------------------------------------------------------
init_paths:
    FUNC 0
    xor  ecx, ecx
    lea  rdx, [exePath]
    mov  r8d, 1024
    call GetModuleFileNameW
    mov  eax, eax                       ; DWORD result: clear the upper half
    lea  rsi, [exePath]
    lea  rbx, [rsi + rax*2]             ; one past the last character
.find_slash:
    cmp  rbx, rsi
    jbe  .found
    cmp  word [rbx - 2], '\'
    je   .found
    sub  rbx, 2
    jmp  .find_slash
.found:
    sub  rbx, rsi
    shr  rbx, 1                         ; directory length incl. the backslash
    inc  rbx                            ; + room for NUL (lstrcpynW counts it)

    lea  rcx, [urlsPath]
    mov  rdx, rsi
    mov  r8d, ebx
    call lstrcpynW
    lea  rcx, [urlsPath]
    lea  rdx, [szUrlsFile]
    call lstrcatW

    lea  rcx, [iniPath]
    mov  rdx, rsi
    mov  r8d, ebx
    call lstrcpynW
    lea  rcx, [iniPath]
    lea  rdx, [szIniFile]
    call lstrcatW
    ENDFUNC

; ---------------------------------------------------------------------------
; make_control(rcx = exstyle, rdx = class, r8 = text, r9 = style, ARG5 = id)
;   -> rax = hwnd. Creates a child of hMain and gives it the UI font.
; ---------------------------------------------------------------------------
make_control:
    FUNC 0
    mov  eax, [ARG5]
    mov  qword [rsp + 32], 0            ; x, y, w, h: WM_SIZE lays them out
    mov  qword [rsp + 40], 0
    mov  qword [rsp + 48], 0
    mov  qword [rsp + 56], 0
    mov  r10, [hMain]
    mov  [rsp + 64], r10
    mov  [rsp + 72], rax                ; hMenu = control id
    mov  r10, [hInst]
    mov  [rsp + 80], r10
    mov  qword [rsp + 88], 0
    call CreateWindowExW
    mov  rbx, rax
    mov  rcx, rax
    mov  edx, WM_SETFONT
    mov  r8, [hFont]
    xor  r9d, r9d
    call SendMessageW
    mov  rax, rbx
    ENDFUNC

; ---------------------------------------------------------------------------
; WndProc(rcx = hwnd, edx = msg, r8 = wParam, r9 = lParam)
; ---------------------------------------------------------------------------
WndProc:
    FUNC 0
    mov  r12, rcx
    mov  r13d, edx
    mov  r14, r8
    mov  r15, r9

    cmp  r13d, WM_CREATE
    je   .create
    cmp  r13d, WM_SIZE
    je   .size
    cmp  r13d, WM_COMMAND
    je   .command
    cmp  r13d, WM_CTLCOLORSTATIC
    je   .ctlcolor
    cmp  r13d, WM_GETMINMAXINFO
    je   .minmax
    cmp  r13d, WM_DROPFILES
    je   .drop
    cmp  r13d, WM_ACTIVATE
    je   .activate
    cmp  r13d, WM_SETFOCUS
    je   .setfocus
    cmp  r13d, WM_CLOSE
    je   .close
    cmp  r13d, WM_DESTROY
    je   .destroy

.default:
    mov  rcx, r12
    mov  edx, r13d
    mov  r8, r14
    mov  r9, r15
    call DefWindowProcW
    jmp  .ret

.zero:
    xor  eax, eax
.ret:
    ENDFUNC

; ---- WM_CREATE: build the controls, restore the saved list -----------------
.create:
    mov  [hMain], r12

    mov  dword [rsp + 32], ID_HINT
    xor  ecx, ecx
    lea  rdx, [szStatic]
    lea  r8, [szHint]
    mov  r9d, WS_CHILD | WS_VISIBLE | SS_NOPREFIX | SS_ENDELLIPSIS
    call make_control
    mov  [hHint], rax

    mov  dword [rsp + 32], ID_EDIT
    mov  ecx, WS_EX_CLIENTEDGE
    lea  rdx, [szEdit]
    lea  r8, [szEmpty]
    mov  r9d, WS_CHILD | WS_VISIBLE | WS_TABSTOP | WS_VSCROLL | WS_HSCROLL | ES_MULTILINE | ES_AUTOVSCROLL | ES_AUTOHSCROLL | ES_NOHIDESEL | ES_WANTRETURN
    call make_control
    mov  [hEdit], rax
    mov  [hLastFocus], rax

    mov  dword [rsp + 32], ID_BRLABEL
    xor  ecx, ecx
    lea  rdx, [szStatic]
    lea  r8, [szBrLabel]
    mov  r9d, WS_CHILD | WS_VISIBLE
    call make_control
    mov  [hBrLabel], rax

    mov  dword [rsp + 32], ID_COMBO
    xor  ecx, ecx
    lea  rdx, [szCombo]
    lea  r8, [szEmpty]
    mov  r9d, WS_CHILD | WS_VISIBLE | WS_TABSTOP | WS_VSCROLL | CBS_DROPDOWNLIST
    call make_control
    mov  [hCombo], rax

    mov  dword [rsp + 32], ID_LOAD
    xor  ecx, ecx
    lea  rdx, [szButton]
    lea  r8, [szLoadBtn]
    mov  r9d, WS_CHILD | WS_VISIBLE | WS_TABSTOP
    call make_control
    mov  [hLoad], rax

    mov  dword [rsp + 32], IDOK
    xor  ecx, ecx
    lea  rdx, [szButton]
    lea  r8, [szOpenBtn]
    mov  r9d, WS_CHILD | WS_VISIBLE | WS_TABSTOP | BS_DEFPUSHBUTTON
    call make_control
    mov  [hOpen], rax

    mov  dword [rsp + 32], ID_STATUS
    xor  ecx, ecx
    lea  rdx, [szStatic]
    lea  r8, [szEmpty]
    mov  r9d, WS_CHILD | WS_VISIBLE | SS_NOPREFIX | SS_ENDELLIPSIS
    call make_control
    mov  [hStatus], rax

    ; edit box: no 32K text cap, a little inner padding
    mov  rcx, [hEdit]
    mov  edx, EM_SETLIMITTEXT
    xor  r8d, r8d
    xor  r9d, r9d
    call SendMessageW
    mov  ecx, 4
    call scale
    mov  r9d, eax
    shl  r9d, 16
    or   r9d, eax
    mov  rcx, [hEdit]
    mov  edx, EM_SETMARGINS
    mov  r8d, 3                         ; EC_LEFTMARGIN | EC_RIGHTMARGIN
    call SendMessageW

    ; browser list
    lea  rbx, [browsers]
    mov  esi, NBROWSERS
.add_browser:
    mov  rcx, [hCombo]
    mov  edx, CB_ADDSTRING
    xor  r8d, r8d
    mov  r9, [rbx]
    call SendMessageW
    add  rbx, BROWSER_SIZE
    dec  esi
    jnz  .add_browser

    ; last used browser (OpenTabs.ini)
    lea  rcx, [szIniSec]
    lea  rdx, [szIniKey]
    xor  r8d, r8d
    lea  r9, [iniPath]
    call GetPrivateProfileIntW
    cmp  eax, NBROWSERS
    jb   .sel_ok
    xor  eax, eax
.sel_ok:
    mov  [savedSel], eax
    mov  rcx, [hCombo]
    mov  edx, CB_SETCURSEL
    mov  r8d, eax
    xor  r9d, r9d
    call SendMessageW

    ; last used list (urls.txt)
    lea  rcx, [urlsPath]
    call load_file
    mov  byte [dirty], 0
    lea  rcx, [szStLoaded]
    test eax, eax
    jnz  .welcome
    lea  rcx, [szStWelcome]
.welcome:
    xor  edx, edx
    call set_status

    mov  rcx, r12
    mov  edx, 1
    call DragAcceptFiles
    jmp  .zero

; ---- WM_SIZE ---------------------------------------------------------------
.size:
    cmp  r14d, 1                        ; SIZE_MINIMIZED
    je   .zero
    movzx ecx, r15w
    mov  edx, r15d
    shr  edx, 16
    call layout
    jmp  .zero

; ---- WM_COMMAND ------------------------------------------------------------
.command:
    movzx eax, r14w                     ; control id
    mov  ecx, r14d
    shr  ecx, 16                        ; notification code
    cmp  eax, ID_EDIT
    je   .cmd_edit
    cmp  eax, IDCANCEL                  ; Esc: do nothing
    je   .zero
    test ecx, ecx                       ; the rest: BN_CLICKED (0) only
    jnz  .default
    cmp  eax, IDOK
    je   .cmd_open
    cmp  eax, ID_LOAD
    je   .cmd_load
    jmp  .default
.cmd_edit:
    cmp  ecx, EN_CHANGE
    jne  .zero
    mov  byte [dirty], 1
    jmp  .zero
.cmd_open:
    call do_open
    jmp  .zero
.cmd_load:
    call do_load_dialog
    jmp  .zero

; ---- WM_CTLCOLORSTATIC: white labels, grey/red status line -----------------
.ctlcolor:
    mov  ecx, COLOR_WINDOW
    call GetSysColor
    mov  rcx, r14
    mov  edx, eax
    call SetBkColor
    cmp  r15, [hStatus]
    jne  .cc_brush
    mov  edx, 0x00555555                ; grey
    cmp  byte [statusErr], 0
    je   .cc_text
    mov  edx, 0x000020C0                ; red (COLORREF is 0x00BBGGRR)
.cc_text:
    mov  rcx, r14
    call SetTextColor
.cc_brush:
    mov  ecx, COLOR_WINDOW
    call GetSysColorBrush
    jmp  .ret

; ---- WM_GETMINMAXINFO: smallest sensible window ----------------------------
.minmax:
    mov  ecx, 480
    call scale
    mov  [r15 + 24], eax                ; ptMinTrackSize.x
    mov  ecx, 300
    call scale
    mov  [r15 + 28], eax                ; ptMinTrackSize.y
    jmp  .zero

; ---- WM_DROPFILES: a .txt dragged onto the window --------------------------
.drop:
    mov  rcx, r14
    xor  edx, edx
    lea  r8, [pathBuf]
    mov  r9d, 1024
    call DragQueryFileW
    mov  ebx, eax
    mov  rcx, r14
    call DragFinish
    test ebx, ebx
    jz   .zero
    lea  rcx, [pathBuf]
    call load_from_user
    jmp  .zero

; ---- focus: remember the focused control across window switches ----------
.activate:
    test r14w, r14w                     ; WA_INACTIVE
    jnz  .default
    call GetFocus
    test rax, rax
    jz   .default
    cmp  rax, r12
    je   .default
    mov  [hLastFocus], rax
    jmp  .default
.setfocus:
    mov  rcx, [hLastFocus]
    call SetFocus
    jmp  .zero

; ---- WM_CLOSE / WM_DESTROY -------------------------------------------------
.close:
    call save_all
    mov  rcx, r12
    call DestroyWindow
    jmp  .zero
.destroy:
    xor  ecx, ecx
    call PostQuitMessage
    jmp  .zero

; ---------------------------------------------------------------------------
; layout(ecx = client width, edx = client height). Units below are 96-DPI px.
;
;   [hint label ...........................................]
;   [edit box .............................................]
;   [Browser:] [combo.........]      [Load list...] [Open all]
;   [status line ..........................................]
; ---------------------------------------------------------------------------
layout:
    FUNC 0
    mov  r12d, ecx                      ; w
    mov  r13d, edx                      ; h
    mov  ecx, 12
    call scale
    mov  r14d, eax                      ; margin
    mov  esi, r12d
    sub  esi, r14d
    sub  esi, r14d                      ; inner width
    jns  .w_ok
    xor  esi, esi
.w_ok:
    mov  ecx, 30
    call scale
    mov  ebx, r13d
    sub  ebx, eax                       ; status y
    mov  ecx, 36
    call scale
    mov  r15d, ebx
    sub  r15d, eax                      ; button row y

    ; hint label: (m, m, iw, 20)
    mov  ecx, 20
    call scale
    mov  [rsp + 32], eax
    mov  dword [rsp + 40], 1
    mov  rcx, [hHint]
    mov  edx, r14d
    mov  r8d, r14d
    mov  r9d, esi
    call MoveWindow

    ; edit: (m, m+24, iw, rowY-10 - that)
    mov  ecx, 24
    call scale
    lea  edi, [r14 + rax]
    mov  ecx, 10
    call scale
    mov  edx, r15d
    sub  edx, eax
    sub  edx, edi
    jns  .h_ok
    xor  edx, edx
.h_ok:
    mov  [rsp + 32], edx
    mov  dword [rsp + 40], 1
    mov  rcx, [hEdit]
    mov  edx, r14d
    mov  r8d, edi
    mov  r9d, esi
    call MoveWindow

    ; "Browser:" label: (m, rowY+6, 60, 20)
    mov  ecx, 20
    call scale
    mov  [rsp + 32], eax
    mov  ecx, 6
    call scale
    lea  edi, [r15 + rax]
    mov  ecx, 60
    call scale
    mov  r9d, eax
    mov  dword [rsp + 40], 1
    mov  rcx, [hBrLabel]
    mov  edx, r14d
    mov  r8d, edi
    call MoveWindow

    ; combo: (m+62, rowY+2, 180, 300 incl. drop-down)
    mov  ecx, 300
    call scale
    mov  [rsp + 32], eax
    mov  ecx, 2
    call scale
    lea  edi, [r15 + rax]
    mov  ecx, 62
    call scale
    lea  ebx, [r14 + rax]
    mov  ecx, 180
    call scale
    mov  r9d, eax
    mov  dword [rsp + 40], 1
    mov  rcx, [hCombo]
    mov  edx, ebx
    mov  r8d, edi
    call MoveWindow

    ; "Open all": right-aligned (w-m-110, rowY, 110, 28)
    mov  ecx, 28
    call scale
    mov  [rsp + 32], eax
    mov  ecx, 110
    call scale
    mov  edi, r12d
    sub  edi, r14d
    sub  edi, eax                       ; x
    mov  r9d, eax
    mov  dword [rsp + 40], 1
    mov  rcx, [hOpen]
    mov  edx, edi
    mov  r8d, r15d
    call MoveWindow

    ; "Load list...": just left of it (x-8-110, rowY, 110, 28)
    mov  ecx, 28
    call scale
    mov  [rsp + 32], eax
    mov  ecx, 118
    call scale
    sub  edi, eax
    mov  ecx, 110
    call scale
    mov  r9d, eax
    mov  dword [rsp + 40], 1
    mov  rcx, [hLoad]
    mov  edx, edi
    mov  r8d, r15d
    call MoveWindow

    ; status line: (m, statusY, iw, 20)
    mov  ecx, 30
    call scale
    mov  ebx, r13d
    sub  ebx, eax
    mov  ecx, 20
    call scale
    mov  [rsp + 32], eax
    mov  dword [rsp + 40], 1
    mov  rcx, [hStatus]
    mov  edx, r14d
    mov  r8d, ebx
    mov  r9d, esi
    call MoveWindow
    ENDFUNC

; ---------------------------------------------------------------------------
; load_file(rcx = path) -> eax = 1 if the edit box now holds the file
;   Accepts UTF-8 (with or without BOM), UTF-16 LE (BOM) or the ANSI code
;   page; turns LF / CR line endings into the CRLF the edit control needs.
; ---------------------------------------------------------------------------
load_file:
    FUNC 32                             ; L(0) bytes read, L(8) size,
    mov  dword [L(20)], 0               ; L(16) MBTWC flags, L(20) result
    xor  r15d, r15d                     ; temp UTF-16 buffer (to free)

    mov  edx, GENERIC_READ
    mov  r8d, 1                         ; FILE_SHARE_READ
    xor  r9d, r9d
    mov  dword [rsp + 32], OPEN_EXISTING
    mov  dword [rsp + 40], 0x80         ; FILE_ATTRIBUTE_NORMAL
    mov  qword [rsp + 48], 0
    call CreateFileW
    cmp  rax, INVALID_HANDLE
    je   .out
    mov  rbx, rax

    mov  rcx, rbx
    lea  rdx, [L(8)]
    call GetFileSizeEx
    test eax, eax
    jz   .close
    mov  r12, [L(8)]
    cmp  r12, 16 * 1024 * 1024          ; a URL list, not a database
    ja   .close

    mov  rcx, [hHeap]
    xor  edx, edx
    lea  r8, [r12 + 4]
    call HeapAlloc
    test rax, rax
    jz   .close
    mov  rsi, rax                       ; raw bytes

    mov  rcx, rbx
    mov  rdx, rsi
    mov  r8d, r12d
    lea  r9, [L(0)]
    mov  qword [rsp + 32], 0
    call ReadFile
    mov  edi, eax
    mov  rcx, rbx
    call CloseHandle
    test edi, edi
    jz   .free
    mov  r12d, [L(0)]

    ; --- decode to UTF-16 -> r13 = chars, r14d = count
    cmp  r12d, 2
    jb   .utf8
    cmp  word [rsi], 0xFEFF             ; bytes FF FE: UTF-16 LE
    jne  .utf8
    lea  r13, [rsi + 2]
    lea  r14d, [r12 - 2]
    shr  r14d, 1
    jmp  .normalize
.utf8:
    mov  r13, rsi
    mov  r14d, r12d
    cmp  r14d, 3
    jb   .no_bom
    cmp  word [r13], 0xBBEF             ; bytes EF BB BF: UTF-8 BOM
    jne  .no_bom
    cmp  byte [r13 + 2], 0xBF
    jne  .no_bom
    add  r13, 3
    sub  r14d, 3
.no_bom:
    test r14d, r14d
    jz   .normalize
    mov  edi, CP_UTF8
    mov  dword [L(16)], 8               ; MB_ERR_INVALID_CHARS
.measure:
    mov  ecx, edi
    mov  edx, [L(16)]
    mov  r8, r13
    mov  r9d, r14d
    mov  qword [rsp + 32], 0
    mov  qword [rsp + 40], 0
    call MultiByteToWideChar
    test eax, eax
    jnz  .measured
    test edi, edi                       ; not UTF-8: retry as the ANSI page
    jz   .free
    xor  edi, edi
    mov  dword [L(16)], 0
    jmp  .measure
.measured:
    mov  eax, eax                       ; int result: clear the upper half
    mov  [L(24)], eax
    mov  rcx, [hHeap]
    xor  edx, edx
    lea  r8, [rax*2 + 2]
    call HeapAlloc
    test rax, rax
    jz   .free
    mov  r15, rax
    mov  ecx, edi
    mov  edx, [L(16)]
    mov  r8, r13
    mov  r9d, r14d
    mov  [rsp + 32], r15
    mov  eax, [L(24)]
    mov  [rsp + 40], rax
    call MultiByteToWideChar
    mov  r14d, eax
    mov  r13, r15

.normalize:
    mov  rcx, [hHeap]                   ; worst case every char becomes CRLF
    xor  edx, edx
    mov  r8d, r14d
    shl  r8, 2
    add  r8, 4
    call HeapAlloc
    test rax, rax
    jz   .free
    mov  rdi, rax
    mov  rdx, rax                       ; write cursor
    xor  ecx, ecx                       ; read index
.nl_loop:
    cmp  ecx, r14d
    jae  .nl_done
    movzx eax, word [r13 + rcx*2]
    inc  ecx
    test eax, eax                       ; drop stray NULs
    jz   .nl_loop
    cmp  eax, 13
    je   .cr
    cmp  eax, 10
    je   .crlf
    mov  [rdx], ax
    add  rdx, 2
    jmp  .nl_loop
.cr:
    cmp  ecx, r14d
    jae  .crlf
    cmp  word [r13 + rcx*2], 10         ; CR LF: swallow the LF
    jne  .crlf
    inc  ecx
.crlf:
    mov  dword [rdx], 0x000A000D
    add  rdx, 4
    jmp  .nl_loop
.nl_done:
    mov  word [rdx], 0
    mov  rcx, [hEdit]
    mov  rdx, rdi
    call SetWindowTextW
    mov  dword [L(20)], 1
    mov  rcx, [hHeap]
    xor  edx, edx
    mov  r8, rdi
    call HeapFree

.free:
    test r15, r15
    jz   .free_raw
    mov  rcx, [hHeap]
    xor  edx, edx
    mov  r8, r15
    call HeapFree
.free_raw:
    mov  rcx, [hHeap]
    xor  edx, edx
    mov  r8, rsi
    call HeapFree
    jmp  .out
.close:
    mov  rcx, rbx
    call CloseHandle
.out:
    mov  eax, [L(20)]
    ENDFUNC

; ---------------------------------------------------------------------------
; load_from_user(rcx = path): Load button / drag-and-drop
; ---------------------------------------------------------------------------
load_from_user:
    FUNC 0
    mov  rbx, rcx
    call load_file
    test eax, eax
    jz   .err
    mov  byte [dirty], 1
    lea  rax, [rbx]                     ; find the file name part of the path
    mov  rsi, rbx
.scan:
    movzx ecx, word [rax]
    test ecx, ecx
    jz   .named
    add  rax, 2
    cmp  ecx, '\'
    jne  .scan
    mov  rsi, rax
    jmp  .scan
.named:
    lea  rcx, [statusBuf]
    lea  rdx, [fmtLoaded]
    mov  r8, rsi
    call wsprintfW
    lea  rcx, [statusBuf]
    xor  edx, edx
    call set_status
    jmp  .out
.err:
    lea  rcx, [szStReadErr]
    mov  edx, 1
    call set_status
.out:
    ENDFUNC

; ---------------------------------------------------------------------------
; do_load_dialog: the standard "Open file" dialog
; ---------------------------------------------------------------------------
do_load_dialog:
    FUNC 0
    lea  rdi, [ofn]
    xor  eax, eax
    mov  ecx, 152
    rep  stosb
    mov  dword [ofn], 152               ; lStructSize
    mov  rax, [hMain]
    mov  [ofn + 8], rax                 ; hwndOwner
    lea  rax, [szFilter]
    mov  [ofn + 24], rax                ; lpstrFilter
    mov  word [pathBuf], 0
    lea  rax, [pathBuf]
    mov  [ofn + 48], rax                ; lpstrFile
    mov  dword [ofn + 56], 1024         ; nMaxFile
    mov  dword [ofn + 96], 0x81804      ; EXPLORER|FILEMUSTEXIST|PATHMUSTEXIST|HIDEREADONLY
    lea  rcx, [ofn]
    call GetOpenFileNameW
    test eax, eax
    jz   .out
    lea  rcx, [pathBuf]
    call load_from_user
.out:
    ENDFUNC

; ---------------------------------------------------------------------------
; save_file(rcx = path) -> eax = 1 on success. Writes the edit box as UTF-8.
; ---------------------------------------------------------------------------
save_file:
    FUNC 16
    mov  r12, rcx
    xor  r15d, r15d                     ; result

    mov  rcx, [hEdit]
    call GetWindowTextLengthW
    mov  r13d, eax
    mov  rcx, [hHeap]
    xor  edx, edx
    lea  r8, [r13*2 + 2]
    call HeapAlloc
    test rax, rax
    jz   .out
    mov  rsi, rax
    mov  rcx, [hEdit]
    mov  rdx, rsi
    lea  r8d, [r13 + 1]
    call GetWindowTextW
    mov  r13d, eax

    xor  r14d, r14d                     ; UTF-8 byte count
    test r13d, r13d
    jz   .sized
    mov  ecx, CP_UTF8
    xor  edx, edx
    mov  r8, rsi
    mov  r9d, r13d
    mov  qword [rsp + 32], 0
    mov  qword [rsp + 40], 0
    mov  qword [rsp + 48], 0
    mov  qword [rsp + 56], 0
    call WideCharToMultiByte
    mov  r14d, eax
.sized:
    mov  rcx, [hHeap]
    xor  edx, edx
    lea  r8, [r14 + 1]
    call HeapAlloc
    test rax, rax
    jz   .free_text
    mov  rdi, rax
    test r14d, r14d
    jz   .write
    mov  ecx, CP_UTF8
    xor  edx, edx
    mov  r8, rsi
    mov  r9d, r13d
    mov  [rsp + 32], rdi
    mov  [rsp + 40], r14
    mov  qword [rsp + 48], 0
    mov  qword [rsp + 56], 0
    call WideCharToMultiByte

.write:
    mov  rcx, r12
    mov  edx, GENERIC_WRITE
    xor  r8d, r8d
    xor  r9d, r9d
    mov  dword [rsp + 32], CREATE_ALWAYS
    mov  dword [rsp + 40], 0x80
    mov  qword [rsp + 48], 0
    call CreateFileW
    cmp  rax, INVALID_HANDLE
    je   .free_utf8
    mov  rbx, rax
    mov  rcx, rbx
    mov  rdx, rdi
    mov  r8d, r14d
    lea  r9, [L(0)]
    mov  qword [rsp + 32], 0
    call WriteFile
    mov  r15d, eax
    mov  rcx, rbx
    call CloseHandle

.free_utf8:
    mov  rcx, [hHeap]
    xor  edx, edx
    mov  r8, rdi
    call HeapFree
.free_text:
    mov  rcx, [hHeap]
    xor  edx, edx
    mov  r8, rsi
    call HeapFree
.out:
    mov  eax, r15d
    ENDFUNC

; ---------------------------------------------------------------------------
; save_all: persist the list (if edited) and the browser choice (if changed)
; ---------------------------------------------------------------------------
save_all:
    FUNC 0
    cmp  byte [dirty], 0
    je   .browser
    lea  rcx, [urlsPath]
    call save_file
    test eax, eax
    jz   .browser
    mov  byte [dirty], 0
.browser:
    mov  rcx, [hCombo]
    mov  edx, CB_GETCURSEL
    xor  r8d, r8d
    xor  r9d, r9d
    call SendMessageW
    cmp  eax, NBROWSERS
    jae  .out
    cmp  eax, [savedSel]
    je   .out
    mov  [savedSel], eax
    add  eax, '0'
    mov  [selBuf], ax
    mov  word [selBuf + 2], 0
    lea  rcx, [szIniSec]
    lea  rdx, [szIniKey]
    lea  r8, [selBuf]
    lea  r9, [iniPath]
    call WritePrivateProfileStringW
.out:
    ENDFUNC

; ---------------------------------------------------------------------------
; launch(rcx = file, rdx = parameters or 0) -> eax = nonzero on success
; ---------------------------------------------------------------------------
launch:
    FUNC 0
    mov  r12, rcx
    mov  r13, rdx
    lea  rdi, [sei]
    xor  eax, eax
    mov  ecx, 112
    rep  stosb
    mov  dword [sei], 112               ; cbSize
    mov  dword [sei + 4], 0x500         ; SEE_MASK_FLAG_NO_UI | SEE_MASK_NOASYNC
    mov  rax, [hMain]
    mov  [sei + 8], rax                 ; hwnd
    lea  rax, [szOpenVerb]
    mov  [sei + 16], rax                ; lpVerb
    mov  [sei + 24], r12                ; lpFile
    mov  [sei + 32], r13                ; lpParameters
    mov  dword [sei + 48], 1            ; nShow = SW_SHOWNORMAL
    lea  rcx, [sei]
    call ShellExecuteExW
    ENDFUNC

; ---------------------------------------------------------------------------
; do_open: the whole point of the app
;
;   1. split the edit box into lines, trim them, skip blanks and # comments
;   2. add https:// to anything without a scheme ("github.com" works)
;   3. a named browser gets every URL in one command line, so it opens them
;      as tabs of one window (split into chunks if the list is huge);
;      "Default browser" gets one shell "open" per URL.
; ---------------------------------------------------------------------------
do_open:
    FUNC 32                             ; L(0) chunks launched, L(8) url end
    mov  rcx, [hCombo]
    mov  edx, CB_GETCURSEL
    xor  r8d, r8d
    xor  r9d, r9d
    call SendMessageW
    cmp  eax, NBROWSERS
    jb   .sel_ok
    xor  eax, eax
.sel_ok:
    imul eax, eax, BROWSER_SIZE
    lea  rbx, [browsers]
    add  rbx, rax                       ; rbx = browser table entry

    ; --- grab the text
    mov  rcx, [hEdit]
    call GetWindowTextLengthW
    mov  r13d, eax
    mov  rcx, [hHeap]
    xor  edx, edx
    lea  r8, [r13*2 + 2]
    call HeapAlloc
    test rax, rax
    jz   .out
    mov  rsi, rax
    mov  rcx, [hEdit]
    mov  rdx, rsi
    lea  r8d, [r13 + 1]
    call GetWindowTextW
    mov  r13d, eax

    ; --- URL list buffer: each char may become 3 (%22), each line +9
    mov  rcx, [hHeap]
    xor  edx, edx
    imul r8, r13, 24
    add  r8, 64
    call HeapAlloc
    test rax, rax
    jz   .free_text
    mov  rdi, rax

    ; --- parse: rdi <- "url\0url\0...\0\0", r12d = count
    mov  r8, rsi                        ; read cursor
    lea  r9, [rsi + r13*2]              ; end of text
    mov  r10, rdi                       ; write cursor
    xor  r12d, r12d
.line:
    cmp  r8, r9
    jae  .parsed
    movzx eax, word [r8]                ; skip leading blanks and empty lines
    cmp  eax, ' '
    je   .skip
    cmp  eax, 9
    je   .skip
    cmp  eax, 13
    je   .skip
    cmp  eax, 10
    je   .skip
    jmp  .line_start
.skip:
    add  r8, 2
    jmp  .line
.line_start:
    mov  r14, r8                        ; find end of line -> r14
.find_eol:
    cmp  r14, r9
    jae  .eol
    movzx eax, word [r14]
    cmp  eax, 13
    je   .eol
    cmp  eax, 10
    je   .eol
    add  r14, 2
    jmp  .find_eol
.eol:
    mov  rcx, r14                       ; trim trailing blanks -> rcx
.trim:
    cmp  rcx, r8
    jbe  .trimmed
    movzx eax, word [rcx - 2]
    cmp  eax, ' '
    je   .trim_one
    cmp  eax, 9
    jne  .trimmed
.trim_one:
    sub  rcx, 2
    jmp  .trim
.trimmed:
    cmp  word [r8], '#'                 ; comment line
    je   .next_line

    ; scheme = letter (letter | digit | + - .)* "://"
    movzx eax, word [r8]
    or   eax, 0x20
    sub  eax, 'a'
    cmp  eax, 25
    ja   .no_scheme
    lea  rdx, [r8 + 2]
.scheme:
    cmp  rdx, rcx
    jae  .no_scheme
    movzx eax, word [rdx]
    cmp  eax, ':'
    je   .colon
    add  rdx, 2
    mov  r11d, eax
    or   r11d, 0x20
    sub  r11d, 'a'
    cmp  r11d, 25
    jbe  .scheme
    mov  r11d, eax
    sub  r11d, '0'
    cmp  r11d, 9
    jbe  .scheme
    cmp  eax, '+'
    je   .scheme
    cmp  eax, '-'
    je   .scheme
    cmp  eax, '.'
    je   .scheme
    jmp  .no_scheme
.colon:
    lea  rax, [rdx + 6]
    cmp  rax, rcx
    ja   .no_scheme
    cmp  dword [rdx + 2], 0x002F002F    ; "//"
    je   .copy
.no_scheme:
    mov  rax, [szHttps]                 ; prepend "https://" (8 UTF-16 chars)
    mov  [r10], rax
    mov  rax, [szHttps + 8]
    mov  [r10 + 8], rax
    add  r10, 16

.copy:                                  ; copy, escaping " and blanks
    cmp  r8, rcx
    jae  .copied
    movzx eax, word [r8]
    add  r8, 2
    cmp  eax, '"'
    je   .esc_quote
    cmp  eax, ' '
    je   .esc_space
    cmp  eax, 9
    je   .esc_space
    mov  [r10], ax
    add  r10, 2
    jmp  .copy
.esc_quote:
    mov  word [r10], '%'
    mov  dword [r10 + 2], 0x00320032    ; "22"
    add  r10, 6
    jmp  .copy
.esc_space:
    mov  word [r10], '%'
    mov  dword [r10 + 2], 0x00300032    ; "20"
    add  r10, 6
    jmp  .copy
.copied:
    mov  word [r10], 0
    add  r10, 2
    inc  r12d
.next_line:
    mov  r8, r14
    jmp  .line
.parsed:
    mov  word [r10], 0                  ; list terminator

    ; the original text is no longer needed
    mov  rcx, [hHeap]
    xor  edx, edx
    mov  r8, rsi
    call HeapFree

    test r12d, r12d
    jnz  .have_urls
    lea  rcx, [szStNothing]
    mov  edx, 1
    call set_status
    jmp  .free_urls

.have_urls:
    lea  rcx, [szStOpening]
    xor  edx, edx
    call set_status
    mov  rcx, [hStatus]
    call UpdateWindow

    cmp  qword [rbx + 8], 0
    je   .default_browser

    ; --- named browser: "url1" "url2" ... in as few launches as possible
    mov  rcx, [hHeap]
    xor  edx, edx
    imul r8, r13, 30
    add  r8, 128
    call HeapAlloc
    test rax, rax
    jz   .free_urls
    mov  r14, rax                       ; command-line buffer
    mov  r15, rax                       ; its write cursor
    mov  rsi, rdi                       ; URL read cursor
.next_url:
    cmp  word [rsi], 0
    je   .last_chunk
    mov  rdx, rsi
.url_len:
    cmp  word [rdx], 0
    je   .url_end
    add  rdx, 2
    jmp  .url_len
.url_end:
    mov  rax, r15                       ; keep each command line < 30000 chars
    sub  rax, r14
    mov  rcx, rdx
    sub  rcx, rsi
    add  rax, rcx
    cmp  rax, 60000
    jb   .append
    cmp  r15, r14
    je   .append
    mov  [L(8)], rdx
    mov  word [r15 - 2], 0              ; trailing space -> NUL
    mov  rcx, [rbx + 8]
    mov  rdx, r14
    call launch
    test eax, eax
    jz   .launch_failed
    mov  ecx, 1500                      ; let the browser start up
    call Sleep
    mov  r15, r14
    mov  rdx, [L(8)]
.append:
    mov  word [r15], '"'
    add  r15, 2
.append_char:
    cmp  rsi, rdx
    jae  .appended
    mov  ax, [rsi]
    mov  [r15], ax
    add  rsi, 2
    add  r15, 2
    jmp  .append_char
.appended:
    add  rsi, 2                         ; past the NUL
    mov  dword [r15], 0x00200022        ; '"' then ' '
    add  r15, 4
    jmp  .next_url
.last_chunk:
    mov  word [r15 - 2], 0
    mov  rcx, [rbx + 8]
    mov  rdx, r14
    call launch
    test eax, eax
    jz   .launch_failed
    mov  rcx, [hHeap]
    xor  edx, edx
    mov  r8, r14
    call HeapFree
    jmp  .opened

.launch_failed:
    mov  rcx, [hHeap]
    xor  edx, edx
    mov  r8, r14
    call HeapFree
.failed:
    lea  rcx, [statusBuf]
    lea  rdx, [fmtFailed]
    mov  r8, [rbx + 16]
    call wsprintfW
    lea  rcx, [statusBuf]
    mov  edx, 1
    call set_status
    jmp  .free_urls

    ; --- system default browser: one "open" per URL
.default_browser:
    mov  rsi, rdi
    xor  r13d, r13d
.default_next:
    cmp  word [rsi], 0
    je   .opened
    mov  rcx, rsi
    xor  edx, edx
    call launch
    test eax, eax
    jz   .failed
    inc  r13d
    cmp  r13d, 1                        ; after the first one, give a
    jne  .default_skip                  ; cold-starting browser a moment
    cmp  r12d, 1
    je   .default_skip
    mov  ecx, 1500
    call Sleep
.default_skip:
    add  rsi, 2
    cmp  word [rsi - 2], 0
    jne  .default_skip
    jmp  .default_next

.opened:
    lea  rcx, [statusBuf]
    lea  rdx, [fmtOpened1]
    cmp  r12d, 1
    je   .fmt
    lea  rdx, [fmtOpenedN]
.fmt:
    mov  r8d, r12d
    mov  r9, [rbx + 16]
    call wsprintfW
    lea  rcx, [statusBuf]
    xor  edx, edx
    call set_status
    call save_all

.free_urls:
    mov  rcx, [hHeap]
    xor  edx, edx
    mov  r8, rdi
    call HeapFree
    jmp  .out
.free_text:
    mov  rcx, [hHeap]
    xor  edx, edx
    mov  r8, rsi
    call HeapFree
.out:
    ENDFUNC
