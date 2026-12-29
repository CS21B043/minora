; =============================================================================
;  Minora for Windows: your day, one tap away.
;
;  Pure x86-64 assembly (NASM). No C runtime and no frameworks: it talks to
;  Windows directly. The whole window (sky, fireflies, hills, cards, buttons)
;  is drawn by us with GDI+ into one off-screen picture; the only Windows
;  controls are two text boxes, shown while a moment is being edited.
;
;  Ways to run:
;    Minora.exe                 the window
;    Minora.exe --open N        no window: open moment N and exit. This is
;                               what a schedule runs (Task Scheduler, or the
;                               Run key at sign-in), so nothing stays running.
;    Minora.exe --signin        no window: open every moment set to "when I
;                               sign in" and exit (the Store version's
;                               startup task runs it, through MinoraStart.exe)
;    Minora.exe --shot F [edit|toast|rate]
;                               draw the window into the PNG file F and exit
;                               (for checking the design without a screen)
;
;  Build:   windows/build.sh  (macOS / Linux / MSYS2: needs nasm + mingw-w64)
;           windows\build.bat (Windows: needs nasm + mingw-w64 on PATH)
;
;  Calling convention notes (Microsoft x64):
;    args 1-4 in rcx/xmm0, rdx/xmm1, r8/xmm2, r9/xmm3 (by position); args 5+
;    on the stack at [rsp+32], [rsp+40]... above 32 bytes of shadow space.
;    rsp is 16-byte aligned at every call. rbx, rbp, rsi, rdi, r12-r15 and
;    xmm6-xmm15 are callee-saved. GDI+ takes coordinates as 32-bit floats.
;
;  Our own drawing helpers take floats in xmm0-xmm5 in order (x, y, width,
;  height, radius...) and integers in rcx, rdx, r8; they keep xmm6-xmm15.
;  The view is 640 x 520 units, scaled to the screen's DPI; y grows down.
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

IMPORT ExitProcess, GetModuleHandleW, GetModuleFileNameW, GetCommandLineW
IMPORT GetProcessHeap, HeapCompact, CreateFileW, WriteFile, CloseHandle
IMPORT DeleteFileW, GetTempPathW, CreateProcessW, WaitForSingleObject
IMPORT GetExitCodeProcess, Sleep, GetLocalTime, GetTimeFormatEx
IMPORT GetEnvironmentVariableW, lstrcpyW, lstrcpynW, lstrcatW, lstrlenW
IMPORT lstrcmpiW, SetProcessWorkingSetSize, GetCurrentProcess
IMPORT ExpandEnvironmentStringsW, GetCurrentPackageFullName
IMPORT RegisterClassExW, CreateWindowExW, DefWindowProcW, ShowWindow
IMPORT UpdateWindow, GetMessageW, TranslateMessage, DispatchMessageW
IMPORT PostQuitMessage, SendMessageW, CallWindowProcW, SetWindowLongPtrW
IMPORT SetWindowTextW, GetWindowTextW, LoadImageW, LoadCursorW, SetCursor
IMPORT GetCursorPos, ScreenToClient, GetDC, ReleaseDC, BeginPaint, EndPaint
IMPORT InvalidateRect, SetTimer, KillTimer, SetFocus, wsprintfW
IMPORT AdjustWindowRectEx, GetSystemMetrics, ReleaseCapture, DrawIconEx
IMPORT SetWindowPos, DestroyWindow
IMPORT PrivateExtractIconsW, CharUpperW
IMPORT CreateCompatibleDC, CreateDIBSection, SelectObject, BitBlt
IMPORT GetDeviceCaps, CreateFontIndirectW, GetStockObject, SetTextColor
IMPORT SetBkColor, DeleteObject
IMPORT ShellExecuteExW, CommandLineToArgvW, AssocQueryStringW
IMPORT RegGetValueW, RegSetKeyValueW, RegDeleteKeyValueW
IMPORT CoInitializeEx, DwmSetWindowAttribute
IMPORT RoGetActivationFactory, WindowsCreateString, WindowsDeleteString
IMPORT GdiplusStartup, GdiplusShutdown, GdipCreateFromHDC, GdipDeleteGraphics
IMPORT GdipSetSmoothingMode, GdipSetPixelOffsetMode, GdipSetTextRenderingHint
IMPORT GdipScaleWorldTransform, GdipTranslateWorldTransform
IMPORT GdipSaveGraphics, GdipRestoreGraphics
IMPORT GdipCreateSolidFill, GdipSetSolidFillColor, GdipDeleteBrush
IMPORT GdipCreatePen1, GdipSetPenColor, GdipSetPenWidth
IMPORT GdipSetPenLineCap197819, GdipSetPenLineJoin
IMPORT GdipCreatePath, GdipResetPath, GdipStartPathFigure, GdipClosePathFigure
IMPORT GdipAddPathArc, GdipAddPathLine, GdipAddPathBezier, GdipAddPathBeziers
IMPORT GdipAddPathEllipse, GdipFillPath, GdipDrawPath
IMPORT GdipFillRectangle, GdipFillEllipse, GdipDrawEllipse
IMPORT GdipSetClipPath, GdipResetClip
IMPORT GdipCreateLineBrush, GdipSetLinePresetBlend
IMPORT GdipCreateFontFamilyFromName, GdipCreateFont, GdipDeleteFontFamily
IMPORT GdipStringFormatGetGenericTypographic, GdipDrawString
IMPORT GdipMeasureString, GdipGetDC, GdipReleaseDC
IMPORT GdipCreateBitmapFromScan0, GdipSaveImageToFile, GdipDisposeImage

; ---------------------------------------------------------------------------
; Function frames
;   FUNC n    saves every callee-saved register, reserves ARGS bytes for
;             outgoing call arguments plus n bytes of locals (n % 16 == 0),
;             and leaves rsp 16-byte aligned.
;   FUNCX n   the same, and also keeps xmm6-xmm11 for the function's own use.
;   L(x)      address of local byte offset x; A5.. outgoing stack arguments
; ---------------------------------------------------------------------------
%define ARGS 0x60
%define L(x) (rsp + ARGS + (x))
%define A5  (rsp + 32)
%define A6  (rsp + 40)
%define A7  (rsp + 48)
%define A8  (rsp + 56)
%define A9  (rsp + 64)
%define A10 (rsp + 72)
%define A11 (rsp + 80)
%define A12 (rsp + 88)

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

%macro FUNCX 1
    FUNC (%1 + 96)
    movdqa [rsp + ARGS + %1], xmm6
    movdqa [rsp + ARGS + %1 + 16], xmm7
    movdqa [rsp + ARGS + %1 + 32], xmm8
    movdqa [rsp + ARGS + %1 + 48], xmm9
    movdqa [rsp + ARGS + %1 + 64], xmm10
    movdqa [rsp + ARGS + %1 + 80], xmm11
%endmacro

%macro ENDFUNCX 1
    movdqa xmm6, [rsp + ARGS + %1]
    movdqa xmm7, [rsp + ARGS + %1 + 16]
    movdqa xmm8, [rsp + ARGS + %1 + 32]
    movdqa xmm9, [rsp + ARGS + %1 + 48]
    movdqa xmm10, [rsp + ARGS + %1 + 64]
    movdqa xmm11, [rsp + ARGS + %1 + 80]
    ENDFUNC
%endmacro

; floats (all of these use eax; OFF also uses xmm5)
%macro FI 2                             ; xmm = integer constant
    mov  eax, %2
    cvtsi2ss %1, eax
%endmacro
%macro FK 2                             ; xmm = float constant
    mov  eax, __float32__(%2)
    movd %1, eax
%endmacro
%macro OFF 3                            ; xmm = xmm + integer constant
    mov  eax, %3
    cvtsi2ss xmm5, eax
    movss %1, %2
    addss %1, xmm5
%endmacro
%macro RECTI 4                          ; xmm0-xmm3 = x, y, width, height
    FI   xmm0, %1
    FI   xmm1, %2
    FI   xmm2, %3
    FI   xmm3, %4
%endmacro

%macro WSTR 2+                          ; label, "text": NUL-terminated UTF-16
  %1: dw __utf16__(%2), 0
%endmacro

; ---------------------------------------------------------------------------
; Constants
; ---------------------------------------------------------------------------
WM_DESTROY          equ 0x0002
WM_PAINT            equ 0x000F
WM_ERASEBKGND       equ 0x0014
WM_SETCURSOR        equ 0x0020
WM_SETFONT          equ 0x0030
WM_KEYDOWN          equ 0x0100
WM_CHAR             equ 0x0102
WM_TIMER            equ 0x0113
WM_CTLCOLOREDIT     equ 0x0133
WM_LBUTTONDOWN      equ 0x0201
WM_NCLBUTTONDOWN    equ 0x00A1
WM_DPICHANGED       equ 0x02E0
EM_SETMARGINS       equ 0x00D3
EM_SETLIMITTEXT     equ 0x00C5
EM_SETCUEBANNER     equ 0x1501
VK_RETURN           equ 0x0D
VK_ESCAPE           equ 0x1B
WINSTYLE            equ 0x02CA0000      ; caption, close, minimise, clip children
GENERIC_WRITE       equ 0x40000000
CREATE_ALWAYS       equ 2
HKCU                equ 0xFFFFFFFF80000001
HKLM                equ 0xFFFFFFFF80000002

NMOMENTS            equ 3
MOM_NAME            equ 0               ; 64 UTF-16 chars
MOM_WHEN            equ 128
MOM_TIME            equ 132             ; minutes after midnight
MOM_URLS            equ 136             ; 4096 UTF-16 chars, one site per line
MOM_SIZE            equ 8336
URLS_MAX            equ 4095
MAXSITES            equ 64
MAXHITS             equ 64
NSTYLES             equ 16
STYLE_SIZE          equ 24

; "Open it for me": 0 when I tap, 1 at sign-in, 2/3/4 every 15/30/60 minutes,
; 5 every day at a time
WHEN_LOGIN          equ 1
WHEN_DAILY          equ 5

; browser table entry: exe name, short name, new-window flag, private flag,
; style (0 = flag + all URLs, 1 = Firefox: flag + one URL)
B_EXE               equ 0
B_SHORT             equ 8
B_NEWWIN            equ 16
B_PRIVATE           equ 24
B_STYLE             equ 32
BSIZE               equ 40
NBROWSERS           equ 7
PATH_BYTES          equ 520

; header palette: 3 sky colours, hills, sun/moon, its x, y, radius, stars
P_HILL1             equ 12
P_HILL2             equ 16
P_ORB               equ 20
P_ORBX              equ 24
P_ORBY              equ 28
P_ORBR              equ 32
P_STARS             equ 36
PAL_SIZE            equ 40

; what a click does (act_table)
A_PLAY              equ 0
A_EDIT              equ 1
A_BACK              equ 2
A_BROWSER           equ 3
A_MODE              equ 4
A_WHEN              equ 5
A_TIME              equ 6
A_EVERY             equ 7
A_REMOVE            equ 8
A_ADD               equ 9
A_RATE              equ 10
A_LATER             equ 11
A_FEEDBACK          equ 12
A_NONE              equ 13

; colours, 0xAARRGGBB
C_WHITE             equ 0xFFFFFFFF
C_INK               equ 0xFF1B1F2A
C_GREY              equ 0xFF5B5F6B
C_GREY2             equ 0xFF8A8E99
C_LILAC             equ 0xFFF3E8FF
C_CREAM             equ 0xFFF7F3EE
C_CHIP              equ 0xFFF2ECE4
C_LINE              equ 0xFFEAE3DA
C_BORDER            equ 0xFFD8CFC4
C_BORDER2           equ 0xFFE6DED4
C_BORDER3           equ 0xFFC9BFB2
C_ACCENT            equ 0xFFE8590C
C_ACCENT_SOFT       equ 0xFFFFF1E6
C_SELBG             equ 0xFFFFF4EC
C_ICONGREY          equ 0xFF9AA0AC
C_NAVY              equ 0xFF1E2650
C_GOLD              equ 0xFFFFD27A
C_FLY               equ 0xFFFFE7A0
C_FLYGLOW           equ 0x40FFE7A0
C_STAR              equ 0xBFFFFFFF
C_ERR               equ 0xFF9B2C2C
C_ERRFG             equ 0xFFFFB4B4
C_GREEN             equ 0xFF7DE3A0

; ---------------------------------------------------------------------------
section .data
; ---------------------------------------------------------------------------
WSTR szClass,       "MinoraWindow"
WSTR szTitle,       "Minora"
WSTR szBrand,       "Minora"
WSTR szCaption,     "Your day, one tap away."
WSTR szGMorning,    "Good morning"
WSTR szGAfternoon,  "Good afternoon"
WSTR szGEvening,    "Good evening"
WSTR szMoments,     "Your moments"
WSTR szNoSites,     "No websites yet"
WSTR szOneSite,     "1 website"
WSTR fmtSites,      "%d websites"
WSTR fmtMore,       "and %d more"
WSTR szEmptyMoment, "Add the websites you want for this moment."
WSTR szAdd,         "Add"
WSTR szAddHint,     "Add a website, like news.com"
WSTR szOpenIt,      "Open it for me"
WSTR szMMorning,    "Morning"
WSTR szMWork,       "Work"
WSTR szMEvening,    "Evening"
WSTR szUMorning,    `news.google.com\nweather.com\nwikipedia.org`
WSTR szUWork,       `mail.google.com\ncalendar.google.com\ndrive.google.com`
WSTR szUEvening,    `youtube.com\nopen.spotify.com\nnetflix.com`
WSTR szModeTabs,    "Tabs"
WSTR szModeWindow,  "Window"
WSTR szModePrivate, "Private"
WSTR szWTap,        "When I tap"
WSTR szWStart,      "When I sign in"
WSTR szW15,         "Every 15 minutes"
WSTR szW30,         "Every 30 minutes"
WSTR szW60,         "Every hour"
WSTR fmtDailyShort, "Every day, %s"
WSTR szOTap,        "When I tap play"
WSTR szOStart,      "When I sign in to Windows"
WSTR szODaily,      "Every day at"
WSTR fmtBrowser,    "Your moments will open in %s."

WSTR szStNothing,   "Add a website to this moment first."
WSTR fmtTabs1,      "Opened %d website in %s."
WSTR fmtTabsN,      "Opened %d websites in %s."
WSTR fmtWin1,       "Opened %d website in a new %s window."
WSTR fmtWinN,       "Opened %d websites in a new %s window."
WSTR fmtPriv1,      "Opened %d website in a private %s window."
WSTR fmtPrivN,      "Opened %d websites in a private %s window."
WSTR fmtFallback,   "Opened %d as tabs (%s has no new or private windows)."
WSTR fmtMissing,    "Couldn't find %s on this PC. Pick another browser."
WSTR fmtSchedOff,   "%s will open when you tap play."
WSTR fmtSchedLogin, "%s will open each time you sign in to Windows."
WSTR fmtSched15,    "%s will open every 15 minutes."
WSTR fmtSched30,    "%s will open every 30 minutes."
WSTR fmtSched60,    "%s will open every hour."
WSTR fmtSchedDaily, "%s will open every day at %s."
WSTR szSchedFail,   "Couldn't set that up. Please try again."

WSTR szEmpty,       ""
WSTR szSeps,        ` \n\r\t,;`
WSTR szHttps,       "https://"
WSTR szHttpsProto,  "https"
WSTR szOpenVerb,    "open"
WSTR szOpenFlag,    "--open"
WSTR szShotFlag,    "--shot"
WSTR szHourEnv,     "MINORA_HOUR"
WSTR szScaleEnv,    "MINORA_SCALE"
WSTR szEditClass,   "EDIT"
WSTR szSegoe,       "Segoe UI"
WSTR szSegoeSemi,   "Segoe UI Semibold"
WSTR szKey,         "Software\Minora"
WSTR szRunKey,      "Software\Microsoft\Windows\CurrentVersion\Run"
WSTR szAppPaths,    "SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\"
WSTR fmtVName,      "Name%d"
WSTR fmtVSites,     "Sites%d"
WSTR fmtVWhen,      "When%d"
WSTR fmtVTime,      "Time%d"
WSTR szVBrowser,    "Browser"
WSTR szVMode,       "Mode"
WSTR fmtRunVal,     "Minora %d"
WSTR fmtTask,       "Minora\Moment %d"
WSTR szSchDelete,   'schtasks.exe /Delete /F /TN "'
WSTR szSchCreate,   'schtasks.exe /Create /F /TN "'
WSTR szSchXml,      '" /XML "'
WSTR szQuote,       '"'
WSTR fmtOpenArg,    '" --open %d'
WSTR szTaskFile,    "minora-task.xml"
WSTR szAliasPath,   "%LOCALAPPDATA%\Microsoft\WindowsApps\minora.exe"
WSTR szStartExe,    "MinoraStart.exe"
WSTR szSigninFlag,  "--signin"
WSTR szVOpens,      "Opens"
WSTR szVRate,       "RateAsked"
WSTR szRateAsk,     "Enjoying Minora? A rating helps others find it."
WSTR szRateIt,      "Rate it"
WSTR szNotNow,      "Not now"
WSTR szRateUrl,     "ms-windows-store://review/?ProductId=9PBKM4WL8JJF"
WSTR szFeedback,    "Feedback"
WSTR szFeedbackUrl, "https://minora.dhananjayan.com/feedback?v=1.1.0&os=windows"
szStartupClass:     dw __utf16__("Windows.ApplicationModel.StartupTask"), 0
STARTUP_CLASS_LEN   equ 36
szTaskId:           dw __utf16__("MinoraSignIn"), 0
TASK_ID_LEN         equ 12
WSTR szSignInOff,   "Windows has Minora switched off at sign-in. Turn it on in Settings, Apps, Startup."
WSTR xmlHead,       '<?xml version="1.0" encoding="UTF-16"?><Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task"><Triggers>'
WSTR xmlDaily,      '<CalendarTrigger><StartBoundary>2026-01-01T%02d:%02d:00</StartBoundary><ScheduleByDay><DaysInterval>1</DaysInterval></ScheduleByDay></CalendarTrigger>'
WSTR xmlEvery,      '<TimeTrigger><StartBoundary>2026-01-01T00:00:00</StartBoundary><Repetition><Interval>PT%dM</Interval></Repetition></TimeTrigger>'
WSTR xmlMid,        '</Triggers><Settings><MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy><DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries><StopIfGoingOnBatteries>false</StopIfGoingOnBatteries><StartWhenAvailable>true</StartWhenAvailable><ExecutionTimeLimit>PT5M</ExecutionTimeLimit></Settings><Actions><Exec><Command>'
WSTR xmlTail,       '</Command><Arguments>--open %d</Arguments></Exec></Actions></Task>'

WSTR bsDefault,     "your default browser"
WSTR bsChrome,      "Chrome"
WSTR bsEdge,        "Edge"
WSTR bsFirefox,     "Firefox"
WSTR bsBrave,       "Brave"
WSTR bsOpera,       "Opera"
WSTR bsVivaldi,     "Vivaldi"
WSTR bxChrome,      "chrome.exe"
WSTR bxEdge,        "msedge.exe"
WSTR bxFirefox,     "firefox.exe"
WSTR bxBrave,       "brave.exe"
WSTR bxOpera,       "opera.exe"
WSTR bxVivaldi,     "vivaldi.exe"
WSTR fNewWin2,      "--new-window"
WSTR fNewWin1,      "-new-window"
WSTR fIncog,        "--incognito"
WSTR fInPriv,       "--inprivate"
WSTR fPrivate,      "--private"
WSTR fFFPriv,       "-private-window"

align 8
browsers:
    dq 0,         bsDefault, 0,        0
    dd 0, 0
    dq bxChrome,  bsChrome,  fNewWin2, fIncog
    dd 0, 0
    dq bxEdge,    bsEdge,    fNewWin2, fInPriv
    dd 0, 0
    dq bxFirefox, bsFirefox, fNewWin1, fFFPriv
    dd 1, 0
    dq bxBrave,   bsBrave,   fNewWin2, fIncog
    dd 0, 0
    dq bxOpera,   bsOpera,   fNewWin2, fPrivate
    dd 0, 0
    dq bxVivaldi, bsVivaldi, fNewWin2, fIncog
    dd 0, 0

first_moments:                          ; name, websites, daily time
    dq szMMorning, szUMorning
    dd 480, 0
    dq szMWork,    szUWork
    dd 540, 0
    dq szMEvening, szUEvening
    dd 1140, 0

act_table:
    dq act_play, act_edit, act_back, act_browser, act_mode
    dq act_when, act_time, act_every, act_remove, act_add
    dq act_rate, act_later, act_feedback, act_none
rate_at:       dd 3, 10, 30             ; ask for a rating after this many opens
greetings:     dq szGMorning, szGAfternoon, szGEvening, szGEvening
mode_labels:   dq szModeTabs, szModeWindow, szModePrivate
mode_icons:    dq ic_tabs, ic_window, ic_private
when_short:    dq szWTap, szWStart, szW15, szW30, szW60
when_rows:     dq szOTap, szOStart, szODaily, szW30
when_icons:    dq ic_tap, ic_power, ic_sun, ic_repeat
every_labels:  dq szW15, szW30, szW60
sched_fmts:    dq fmtSched15, fmtSched30, fmtSched60
opened_fmts:   dq fmtTabs1, fmtTabsN, fmtWin1, fmtWinN, fmtPriv1, fmtPrivN
interval_min:  dd 15, 30, 60

; text styles: font family, size, style (1 = bold), colour
align 8
style_defs:
    dq szSegoe
    dd 30.0, 1, C_WHITE, 0              ; 0 greeting
    dq szSegoe
    dd 15.0, 0, C_LILAC, 0              ; 1 caption under it
    dq szSegoe
    dd 15.0, 1, C_WHITE, 0              ; 2 brand
    dq szSegoe
    dd 17.0, 1, C_INK, 0                ; 3 headings
    dq szSegoe
    dd 16.0, 1, C_INK, 0                ; 4 card name
    dq szSegoeSemi
    dd 12.0, 0, C_GREY, 0               ; 5 small grey
    dq szSegoe
    dd 11.0, 1, C_WHITE, 0              ; 6 initial in a bubble
    dq szSegoeSemi
    dd 14.0, 0, C_WHITE, 0              ; 7 message
    dq szSegoeSemi
    dd 13.0, 0, C_INK, 0                ; 8 website chip
    dq szSegoeSemi
    dd 14.0, 0, C_INK, 0                ; 9 option row
    dq szSegoeSemi
    dd 13.0, 0, C_INK, 0                ; 10 chosen mode
    dq szSegoe
    dd 13.0, 0, C_GREY, 0               ; 11 other modes
    dq szSegoeSemi
    dd 14.0, 0, C_WHITE, 0              ; 12 button
    dq szSegoe
    dd 14.0, 1, C_ACCENT, 0             ; 13 time of day
    dq szSegoe
    dd 14.0, 0, C_GREY2, 0              ; 14 hint in an empty box
    dq szSegoeSemi
    dd 13.0, 0, C_LILAC, 0              ; 15 small light text (Feedback, Not now)

gdipInput:     dd 1, 0
               dq 0
               dd 0, 0
; Windows.ApplicationModel.IStartupTaskStatics, and IAsyncInfo
iidStartupStatics: dd 0xEE5B60BD
               dw 0xA148, 0x41A7
               db 0xB2, 0x6E, 0xE8, 0xB8, 0x8A, 0x1E, 0x62, 0xF8
iidAsyncInfo:  dd 0x00000036
               dw 0x0000, 0x0000
               db 0xC0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46
clsidPng:      dd 0x557CF406
               dw 0x1A04, 0x11D3
               db 0x9A, 0x73, 0x00, 0x00, 0xF8, 0x1E, 0xF3, 0x2E

; ---------------------------------------------------------------------------
section .rdata
; ---------------------------------------------------------------------------
align 4
grad_p1:   dd 0.0, 0.0
grad_p2:   dd 0.0, 160.0
grad_pos:  dd 0.0, 0.55, 1.0

; sky by time of day: 3 gradient colours, back hill, front hill, sun/moon,
; its x, y, radius, and whether there are stars (and fireflies)
palettes:
    dd 0xFF1E2650, 0xFF6D4F9C, 0xFFF29D5A, 0xFF4A4C86, 0xFF2C3166, 0xFFFFD27A
    dd 520.0, 120.0, 36.0, 1            ; morning
    dd 0xFF2F6FD6, 0xFF5E9BEA, 0xFFBFE0FF, 0xFF6FA36B, 0xFF3F7A4A, 0xFFFFF4C2
    dd 450.0, 62.0, 22.0, 0             ; afternoon
    dd 0xFF241B4D, 0xFF8A3E7A, 0xFFF08A5D, 0xFF5A3D7A, 0xFF2E2150, 0xFFFFB36B
    dd 505.0, 118.0, 32.0, 1            ; evening
    dd 0xFF070B24, 0xFF141A45, 0xFF2E3470, 0xFF262B5C, 0xFF151838, 0xFFF5E6B8
    dd 520.0, 50.0, 18.0, 1             ; night

NSTARS equ 9
stars:                                  ; x, y, radius
    dd 110.0, 22.0, 1.2,  240.0, 14.0, 1.0,  330.0, 48.0, 1.3
    dd 430.0, 18.0, 1.1,  600.0, 58.0, 1.4,  560.0, 96.0, 1.0
    dd 20.0, 100.0, 1.1,  280.0, 120.0, 0.9, 470.0, 70.0, 1.0
NFLIES equ 7
flies:                                  ; x, y: minmini, the fireflies
    dd 300.0, 40.0,  352.0, 74.0,  410.0, 32.0,  452.0, 98.0
    dd 318.0, 112.0, 470.0, 56.0,  395.0, 124.0

; hills: width, height, start x, y, number of curves, then per curve the
; two control points and the end point
hill_head_back:
    dd 640.0, 160.0, 0.0, 122.0
    dd 2
    dd 100.0, 92.0, 200.0, 134.0, 300.0, 110.0
    dd 400.0, 86.0, 500.0, 128.0, 640.0, 98.0
hill_head_front:
    dd 640.0, 160.0, 0.0, 142.0
    dd 2
    dd 130.0, 120.0, 260.0, 156.0, 380.0, 138.0
    dd 480.0, 124.0, 570.0, 146.0, 640.0, 134.0
hill_card1:
    dd 220.0, 58.0, 0.0, 40.0
    dd 2
    dd 40.0, 28.0, 80.0, 46.0, 120.0, 36.0
    dd 160.0, 26.0, 190.0, 40.0, 220.0, 32.0
hill_card2:
    dd 220.0, 58.0, 0.0, 50.0
    dd 2
    dd 50.0, 40.0, 100.0, 56.0, 150.0, 48.0
    dd 180.0, 44.0, 200.0, 50.0, 220.0, 46.0

scenes:                                 ; sky, sun/moon, hills, sun x, y
    dd 0xFFFCD9A8, 0xFFFFB347, 0xFFF4A261, 0xFFE76F51, 170.0, 30.0
    dd 0xFFBFE3F5, 0xFFFFFFFF, 0xFF7FB3D5, 0xFF3B6E8F, 52.0, 22.0
    dd 0xFF2B2F5A, 0xFFF5E6B8, 0xFF4A4C86, 0xFF1E2148, 176.0, 20.0

site_colors:
    dd 0xFF2563EB, 0xFF0EA5E9, 0xFFDC2626, 0xFF16A34A
    dd 0xFF7C3AED, 0xFFEA580C, 0xFFDB2777, 0xFF0D9488

; ---------------------------------------------------------------------------
; Icons: drawing steps on a 24 x 24 grid, y down (the same as the Mac's)
; ---------------------------------------------------------------------------
%macro I_M 2
    dd 1, %1, %2
%endmacro
%macro I_L 2
    dd 2, %1, %2
%endmacro
%macro I_C 6
    dd 3, %1, %2, %3, %4, %5, %6
%endmacro
%macro I_Z 0
    dd 4
%endmacro
%macro I_ARC 6                          ; box x, y, w, h, start, sweep (degrees)
    dd 5, %1, %2, %3, %4, %5, %6
%endmacro
%macro I_OVAL 4
    dd 6, %1, %2, %3, %4
%endmacro
%macro I_FILL 0
    dd 7
%endmacro
%macro I_STROKE 1
    dd 8, %1
%endmacro
%macro I_RR 5
    dd 9, %1, %2, %3, %4, %5
%endmacro
%macro I_C2 0                           ; switch to the second colour
    dd 10
%endmacro
%macro I_END 0
    dd 0
%endmacro

ic_sparkles:                            ; the Minora sparkle
    I_M 10.0, 5.0
    I_C 10.8, 10.5, 12.5, 12.2, 18.0, 13.0
    I_C 12.5, 13.8, 10.8, 15.5, 10.0, 21.0
    I_C 9.2, 15.5, 7.5, 13.8, 2.0, 13.0
    I_C 7.5, 12.2, 9.2, 10.5, 10.0, 5.0
    I_Z
    I_M 18.5, 1.5
    I_C 18.9, 4.3, 19.7, 5.1, 22.5, 5.5
    I_C 19.7, 5.9, 18.9, 6.7, 18.5, 9.5
    I_C 18.1, 6.7, 17.3, 5.9, 14.5, 5.5
    I_C 17.3, 5.1, 18.1, 4.3, 18.5, 1.5
    I_Z
    I_FILL
    I_END
ic_play:
    I_M 7.0, 4.2
    I_L 20.5, 12.0
    I_L 7.0, 19.8
    I_Z
    I_FILL
    I_END
ic_pencil:
    I_M 15.5, 4.5
    I_L 19.5, 8.5
    I_L 8.5, 19.5
    I_L 4.0, 20.0
    I_L 4.5, 15.5
    I_Z
    I_STROKE 2.0
    I_M 13.0, 7.0
    I_L 17.0, 11.0
    I_STROKE 2.0
    I_END
ic_clock:
    I_OVAL 3.0, 3.0, 18.0, 18.0
    I_STROKE 2.0
    I_M 12.0, 7.0
    I_L 12.0, 12.0
    I_L 15.5, 14.5
    I_STROKE 2.0
    I_END
ic_back:
    I_M 15.0, 4.5
    I_L 7.5, 12.0
    I_L 15.0, 19.5
    I_STROKE 2.6
    I_END
ic_fwd:
    I_M 9.0, 4.5
    I_L 16.5, 12.0
    I_L 9.0, 19.5
    I_STROKE 2.6
    I_END
ic_x:
    I_M 6.0, 6.0
    I_L 18.0, 18.0
    I_M 18.0, 6.0
    I_L 6.0, 18.0
    I_STROKE 2.4
    I_END
ic_tabs:                                ; two windows, one behind
    I_RR 8.0, 8.0, 13.0, 13.0, 3.0
    I_STROKE 1.9
    I_M 5.5, 16.0
    I_L 5.0, 16.0
    I_C 3.9, 16.0, 3.0, 15.1, 3.0, 14.0
    I_L 3.0, 5.0
    I_C 3.0, 3.9, 3.9, 3.0, 5.0, 3.0
    I_L 14.0, 3.0
    I_C 15.1, 3.0, 16.0, 3.9, 16.0, 5.0
    I_L 16.0, 5.5
    I_STROKE 1.9
    I_END
ic_window:
    I_RR 2.5, 4.0, 19.0, 16.0, 3.0
    I_STROKE 1.9
    I_M 2.5, 9.0
    I_L 21.5, 9.0
    I_STROKE 1.9
    I_OVAL 4.8, 5.6, 1.9, 1.9
    I_OVAL 7.6, 5.6, 1.9, 1.9
    I_FILL
    I_END
ic_private:                             ; glasses
    I_OVAL 2.0, 10.0, 8.0, 8.0
    I_OVAL 14.0, 10.0, 8.0, 8.0
    I_STROKE 1.9
    I_M 10.0, 13.2
    I_C 11.0, 12.2, 13.0, 12.2, 14.0, 13.2
    I_M 2.4, 12.5
    I_L 4.5, 7.0
    I_M 21.6, 12.5
    I_L 19.5, 7.0
    I_STROKE 1.9
    I_END
ic_tap:                                 ; a tap, with its ripple
    I_OVAL 8.5, 8.5, 7.0, 7.0
    I_FILL
    I_OVAL 4.0, 4.0, 16.0, 16.0
    I_STROKE 1.8
    I_END
ic_power:
    I_ARC 4.5, 5.5, 15.0, 15.0, -60.0, 300.0
    I_STROKE 2.2
    I_M 12.0, 3.0
    I_L 12.0, 11.0
    I_STROKE 2.2
    I_END
ic_sun:
    I_OVAL 7.5, 7.5, 9.0, 9.0
    I_FILL
    I_M 19.0, 12.0
    I_L 21.5, 12.0
    I_M 17.0, 17.0
    I_L 18.7, 18.7
    I_M 12.0, 19.0
    I_L 12.0, 21.5
    I_M 7.0, 17.0
    I_L 5.3, 18.7
    I_M 5.0, 12.0
    I_L 2.5, 12.0
    I_M 7.0, 7.0
    I_L 5.3, 5.3
    I_M 12.0, 5.0
    I_L 12.0, 2.5
    I_M 17.0, 7.0
    I_L 18.7, 5.3
    I_STROKE 2.0
    I_END
ic_repeat:                              ; a circle going clockwise
    I_ARC 4.5, 5.5, 15.0, 15.0, -68.75, 280.75
    I_STROKE 2.2
    I_M 8.6, 5.3
    I_L 3.6, 6.4
    I_L 8.3, 10.6
    I_Z
    I_FILL
    I_END
ic_ok:
    I_OVAL 2.0, 2.0, 20.0, 20.0
    I_FILL
    I_C2
    I_M 7.0, 12.5
    I_L 10.5, 16.0
    I_L 17.0, 8.5
    I_STROKE 2.4
    I_END
ic_err:
    I_OVAL 2.0, 2.0, 20.0, 20.0
    I_FILL
    I_C2
    I_M 12.0, 6.5
    I_L 12.0, 13.0
    I_STROKE 2.6
    I_OVAL 10.6, 15.6, 2.8, 2.8
    I_FILL
    I_END

; ---------------------------------------------------------------------------
section .bss
; ---------------------------------------------------------------------------
alignb 16
hInst         resq 1
hMain         resq 1
memDC         resq 1
g_bits        resq 1
gdipToken     resq 1
g_gfx         resq 1
g_brush       resq 1
g_pen         resq 1
g_path        resq 1
g_fmt         resq 1
g_fname       resq 1
g_fadd        resq 1
g_oldEdit     resq 1
g_hfName      resq 1
g_hfAdd       resq 1
g_shotPath    resq 1
g_argp        resq 1
g_fonts       resq NSTYLES
g_icons       resq NBROWSERS
g_scale       resd 1
g_cw          resd 1
g_ch          resd 1
g_iconPx      resd 1
g_browser     resd 1
g_mode        resd 1
g_defaultIdx  resd 1
g_screen      resd 1
g_edit        resd 1
g_schedMoment resd 1
g_toastOn     resd 1
g_toastErr    resd 1
g_sym2        resd 1
g_nhits       resd 1
g_shot        resd 1
g_timesMade   resd 1
g_wantIcons   resd 1
g_packaged    resd 1                    ; installed from the Microsoft Store
g_rateOn      resd 1                    ; showing "Enjoying Minora?"
g_dib         resq 1                    ; the off-screen picture's bitmap

alignb 16
wc            resb 80                   ; WNDCLASSEXW
msg           resb 48                   ; MSG
bmi           resb 48                   ; BITMAPINFOHEADER
lf            resb 96                   ; LOGFONTW
sei           resb 112                  ; SHELLEXECUTEINFOW
exePath       resw 1024
g_runPath     resw 1024                 ; what a schedule runs
g_defPath     resw 260
g_paths       resb NBROWSERS * PATH_BYTES
g_tmp         resw 1024
g_vname       resw 32
g_regbuf      resb 8192
g_field       resw 1024
g_tmpUrls     resw 4096
g_urls        resw 16384
g_args        resw 32768
g_msg         resw 512
g_toastText   resw 256
g_wlabel      resw 64
g_task        resw 64
g_cmd         resw 2048
g_xml         resw 4096
g_tmpPath     resw 512
g_times       resb 48 * 32
g_hits        resb MAXHITS * 24
g_sites       resb MAXSITES * 16
g_moments     resb NMOMENTS * MOM_SIZE

; ---------------------------------------------------------------------------
section .text
; ---------------------------------------------------------------------------
global start

start:                                  ; process entry point (no C runtime)
    sub  rsp, 40
    call main
    mov  ecx, eax
    call ExitProcess

main:
    FUNC 16
    xor  ecx, ecx
    mov  edx, 6                         ; COINIT_APARTMENTTHREADED | DISABLE_OLE1DDE
    call CoInitializeEx
    xor  ecx, ecx
    call GetModuleHandleW
    mov  [hInst], rax
    xor  ecx, ecx
    lea  rdx, [exePath]
    mov  r8d, 1024
    call GetModuleFileNameW

    ; From the Microsoft Store, Minora runs inside a package: schedules then
    ; start it through its app alias, and the package's startup task starts
    ; it as MinoraStart.exe to open the "when I sign in" moments.
    mov  dword [L(8)], 0
    lea  rcx, [L(8)]
    xor  edx, edx
    call GetCurrentPackageFullName
    cmp  eax, 122                       ; ERROR_INSUFFICIENT_BUFFER: packaged
    jne  .unpackaged
    mov  dword [g_packaged], 1
    lea  rcx, [szAliasPath]
    lea  rdx, [g_runPath]
    mov  r8d, 1024
    call ExpandEnvironmentStringsW
    lea  rcx, [exePath]
    call file_name
    mov  rcx, rax
    lea  rdx, [szStartExe]
    call lstrcmpiW
    test eax, eax
    jnz  .args
    call signin                         ; does not return
.unpackaged:
    lea  rcx, [g_runPath]
    lea  rdx, [exePath]
    call lstrcpyW
.args:
    call GetCommandLineW
    mov  rcx, rax
    lea  rdx, [L(0)]
    call CommandLineToArgvW
    test rax, rax
    jz   .gui
    mov  rbx, rax                       ; argv
    mov  esi, [L(0)]                    ; argc
    cmp  esi, 2
    jb   .gui
    mov  rcx, [rbx + 8]
    lea  rdx, [szOpenFlag]
    call lstrcmpiW
    test eax, eax
    jnz  .not_open
    xor  ecx, ecx                       ; --open [N]
    cmp  esi, 3
    jb   .headless
    mov  rcx, [rbx + 16]
    call wtoi
    mov  ecx, eax
.headless:
    call headless                       ; does not return
.not_open:
    mov  rcx, [rbx + 8]                 ; --signin (from MinoraStart.exe)
    lea  rdx, [szSigninFlag]
    call lstrcmpiW
    test eax, eax
    jnz  .not_signin
    call signin                         ; does not return
.not_signin:
    cmp  esi, 3
    jb   .gui
    mov  rcx, [rbx + 8]                 ; --shot file [edit|toast]
    lea  rdx, [szShotFlag]
    call lstrcmpiW
    test eax, eax
    jnz  .gui
    mov  rax, [rbx + 16]
    mov  [g_shotPath], rax
    mov  dword [g_shot], 1
    cmp  esi, 4
    jb   .gui
    mov  rax, [rbx + 24]
    movzx eax, word [rax]
    cmp  eax, 'e'
    jne  .not_edit
    mov  dword [g_shot], 2
.not_edit:
    cmp  eax, 't'
    jne  .not_toast
    mov  dword [g_shot], 3
.not_toast:
    cmp  eax, 'r'
    jne  .gui
    mov  dword [g_shot], 4
.gui:
    call gui
    ENDFUNC

; wtoi(rcx = digits) -> eax
wtoi:
    xor  eax, eax
.digit:
    movzx edx, word [rcx]
    sub  edx, '0'
    cmp  edx, 9
    ja   .done
    imul eax, eax, 10
    add  eax, edx
    add  rcx, 2
    jmp  .digit
.done:
    ret

; ---------------------------------------------------------------------------
; headless(ecx = moment): open its websites and exit. No window, no GDI+.
; ---------------------------------------------------------------------------
headless:
    FUNC 0
    mov  r12d, ecx
    mov  dword [g_wantIcons], 0
    call scan_browsers
    call load_state
    cmp  r12d, NMOMENTS
    jae  .exit
    mov  ecx, r12d
    call open_moment
    test eax, eax
    jnz  .exit
    call count_open
.exit:
    xor  ecx, ecx
    call ExitProcess

; signin: started at sign-in (Store version): open every moment set to
; "when I sign in", one after another, and exit
signin:
    FUNC 0
    mov  dword [g_wantIcons], 0
    call scan_browsers
    call load_state
    xor  ebx, ebx
.moment:
    mov  ecx, ebx
    call moment_ptr
    cmp  dword [rax + MOM_WHEN], WHEN_LOGIN
    jne  .next
    mov  ecx, ebx
    call open_moment
    test eax, eax
    jnz  .wait
    call count_open
.wait:
    mov  ecx, 1500                      ; let the browser take the first in
    call Sleep
.next:
    inc  ebx
    cmp  ebx, NMOMENTS
    jb   .moment
    xor  ecx, ecx
    call ExitProcess

; ---------------------------------------------------------------------------
; gui: the window
; ---------------------------------------------------------------------------
gui:
    FUNC 32
    xor  ecx, ecx                       ; screen DPI: the view scales with it
    call GetDC
    mov  rbx, rax
    mov  rcx, rax
    mov  edx, 88                        ; LOGPIXELSX
    call GetDeviceCaps
    mov  esi, eax
    xor  ecx, ecx
    mov  rdx, rbx
    call ReleaseDC
    test esi, esi
    jnz  .dpi
    mov  esi, 96
.dpi:
    cmp  dword [g_shot], 0              ; a picture can ask for its own scale
    je   .scaled                        ; (MINORA_SCALE=2: twice as sharp)
    lea  rcx, [szScaleEnv]
    lea  rdx, [L(16)]
    mov  r8d, 8
    call GetEnvironmentVariableW
    test eax, eax
    jz   .scaled
    lea  rcx, [L(16)]
    call wtoi
    test eax, eax
    jz   .scaled
    cmp  eax, 4
    ja   .scaled
    imul esi, eax, 96
.scaled:
    mov  ecx, esi
    call set_scale

    lea  rcx, [gdipToken]
    lea  rdx, [gdipInput]
    xor  r8d, r8d
    call GdiplusStartup
    test eax, eax
    jnz  .fail
    call make_tools
    mov  dword [g_wantIcons], 1
    call scan_browsers
    call load_state

    mov  dword [wc], 80                 ; window class
    mov  dword [wc + 4], 3              ; CS_HREDRAW | CS_VREDRAW
    lea  rax, [WndProc]
    mov  [wc + 8], rax
    mov  rax, [hInst]
    mov  [wc + 24], rax
    mov  rcx, rax
    mov  edx, 1                         ; icon resource 1
    mov  r8d, 1                         ; IMAGE_ICON
    xor  r9d, r9d
    mov  dword [A5], 0
    mov  dword [A6], 0x8040             ; LR_DEFAULTSIZE | LR_SHARED
    call LoadImageW
    mov  [wc + 32], rax
    xor  ecx, ecx
    mov  edx, 32512                     ; IDC_ARROW
    call LoadCursorW
    mov  [wc + 40], rax
    lea  rax, [szClass]
    mov  [wc + 64], rax
    lea  rcx, [wc]
    call RegisterClassExW

    mov  dword [L(0)], 0                ; a window whose inside is the view
    mov  dword [L(4)], 0
    mov  eax, [g_cw]
    mov  [L(8)], eax
    mov  eax, [g_ch]
    mov  [L(12)], eax
    lea  rcx, [L(0)]
    mov  edx, WINSTYLE
    xor  r8d, r8d
    xor  r9d, r9d
    call AdjustWindowRectEx
    mov  r12d, [L(8)]
    sub  r12d, [L(0)]                   ; width
    mov  r13d, [L(12)]
    sub  r13d, [L(4)]                   ; height
    xor  ecx, ecx                       ; SM_CXSCREEN
    call GetSystemMetrics
    sub  eax, r12d
    sar  eax, 1
    mov  r14d, eax
    mov  ecx, 1                         ; SM_CYSCREEN
    call GetSystemMetrics
    sub  eax, r13d
    sar  eax, 1
    jns  .y_ok
    xor  eax, eax
.y_ok:
    mov  r15d, eax
    xor  ecx, ecx
    lea  rdx, [szClass]
    lea  r8, [szTitle]
    mov  r9d, WINSTYLE
    mov  [A5], r14d
    mov  [A6], r15d
    mov  [A7], r12d
    mov  [A8], r13d
    mov  qword [A9], 0
    mov  qword [A10], 0
    mov  rax, [hInst]
    mov  [A11], rax
    mov  qword [A12], 0
    call CreateWindowExW
    test rax, rax
    jz   .fail
    mov  [hMain], rax

    ; title bar in the sky's colour (Windows 11), with light text and buttons
    mov  dword [L(16)], 1
    mov  rcx, [hMain]
    mov  edx, 20                        ; DWMWA_USE_IMMERSIVE_DARK_MODE
    lea  r8, [L(16)]
    mov  r9d, 4
    call DwmSetWindowAttribute
    call palette_index
    imul eax, eax, PAL_SIZE
    lea  rcx, [palettes]
    mov  eax, [rcx + rax]
    bswap eax                           ; 0xAARRGGBB -> 0x00BBGGRR
    shr  eax, 8
    mov  [L(16)], eax
    mov  rcx, [hMain]
    mov  edx, 35                        ; DWMWA_CAPTION_COLOR
    lea  r8, [L(16)]
    mov  r9d, 4
    call DwmSetWindowAttribute
    mov  dword [L(16)], 0x00FFFFFF
    mov  rcx, [hMain]
    mov  edx, 36                        ; DWMWA_TEXT_COLOR
    lea  r8, [L(16)]
    mov  r9d, 4
    call DwmSetWindowAttribute

    ; the off-screen picture we draw into (32-bit, top-down)
    xor  ecx, ecx
    call CreateCompatibleDC
    mov  [memDC], rax
    call make_bits

    mov  eax, [g_shot]
    test eax, eax
    jz   .show
    cmp  eax, 2
    jne  .shot_toast
    xor  ecx, ecx
    call act_edit
.shot_toast:
    cmp  dword [g_shot], 3
    jne  .shot_draw
    mov  eax, [g_browser]               ; "Opened 3 websites in Edge."
    imul eax, eax, BSIZE
    lea  rdx, [browsers]
    mov  r9, [rdx + rax + B_SHORT]
    lea  rcx, [g_msg]
    lea  rdx, [fmtTabsN]
    mov  r8d, 3
    call wsprintfW
    lea  rcx, [g_msg]
    xor  edx, edx
    call toast
.shot_draw:
    cmp  dword [g_shot], 4              ; the rating question, for the design
    jne  .shot_render
    mov  dword [g_rateOn], 1
.shot_render:
    call render
    call save_png
    mov  ecx, eax                       ; 0, or what GDI+ said went wrong
    call ExitProcess

.show:
    call rate_check
    mov  rcx, [hMain]
    mov  edx, 1                         ; SW_SHOWNORMAL
    call ShowWindow
    mov  rcx, [hMain]
    call UpdateWindow
    mov  rcx, [hMain]                   ; once settled, give memory back
    mov  edx, 3
    mov  r8d, 1500
    xor  r9d, r9d
    call SetTimer
.loop:
    lea  rcx, [msg]
    xor  edx, edx
    xor  r8d, r8d
    xor  r9d, r9d
    call GetMessageW
    cmp  eax, 0
    jle  .done
    lea  rcx, [msg]
    call TranslateMessage
    lea  rcx, [msg]
    call DispatchMessageW
    jmp  .loop
.done:
    mov  rcx, [gdipToken]
    call GdiplusShutdown
    xor  eax, eax
    jmp  .out
.fail:
    mov  eax, 1
.out:
    ENDFUNC

; make_tools: one brush, pen, path and text format reused for all drawing,
; and the fonts of the text styles
make_tools:
    FUNC 16
    mov  ecx, C_WHITE
    lea  rdx, [g_brush]
    call GdipCreateSolidFill
    mov  ecx, C_INK
    FK   xmm1, 1.0
    xor  r8d, r8d                       ; UnitWorld: scales with the view
    lea  r9, [g_pen]
    call GdipCreatePen1
    mov  rcx, [g_pen]
    mov  edx, 2                         ; round caps
    mov  r8d, 2
    mov  r9d, 2
    call GdipSetPenLineCap197819
    mov  rcx, [g_pen]
    mov  edx, 2                         ; round joins
    call GdipSetPenLineJoin
    xor  ecx, ecx
    lea  rdx, [g_path]
    call GdipCreatePath
    lea  rcx, [g_fmt]
    call GdipStringFormatGetGenericTypographic
    lea  rbx, [style_defs]
    xor  esi, esi
.font:
    mov  rcx, [rbx]
    xor  edx, edx
    lea  r8, [L(0)]
    call GdipCreateFontFamilyFromName
    test eax, eax
    jz   .family
    lea  rcx, [szSegoe]
    xor  edx, edx
    lea  r8, [L(0)]
    call GdipCreateFontFamilyFromName
.family:
    mov  rcx, [L(0)]
    movss xmm1, [rbx + 8]
    mov  r8d, [rbx + 12]
    xor  r9d, r9d                       ; UnitWorld
    lea  rax, [g_fonts]
    lea  rax, [rax + rsi*8]
    mov  [A5], rax
    call GdipCreateFont
    mov  rcx, [L(0)]
    call GdipDeleteFontFamily
    add  rbx, STYLE_SIZE
    inc  esi
    cmp  esi, NSTYLES
    jb   .font
    ENDFUNC

; ---------------------------------------------------------------------------
; The window procedure
; ---------------------------------------------------------------------------
WndProc:
    FUNC 96                             ; PAINTSTRUCT at L(0), POINT at L(80)
    mov  rbx, rcx
    mov  esi, edx
    mov  rdi, r8
    mov  r12, r9
    cmp  esi, WM_PAINT
    je   .paint
    cmp  esi, WM_ERASEBKGND
    je   .one
    cmp  esi, WM_LBUTTONDOWN
    je   .click
    cmp  esi, WM_SETCURSOR
    je   .cursor
    cmp  esi, WM_TIMER
    je   .timer
    cmp  esi, WM_KEYDOWN
    je   .key
    cmp  esi, WM_CTLCOLOREDIT
    je   .ctlcolor
    cmp  esi, WM_DPICHANGED
    je   .dpi
    cmp  esi, WM_DESTROY
    je   .destroy
.default:
    mov  rcx, rbx
    mov  edx, esi
    mov  r8, rdi
    mov  r9, r12
    call DefWindowProcW
    jmp  .out
.one:
    mov  eax, 1
    jmp  .out

.paint:
    mov  rcx, rbx
    lea  rdx, [L(0)]
    call BeginPaint
    mov  r13, rax
    call render
    mov  rcx, r13
    xor  edx, edx
    xor  r8d, r8d
    mov  r9d, [g_cw]
    mov  eax, [g_ch]
    mov  [A5], eax
    mov  rax, [memDC]
    mov  [A6], rax
    mov  dword [A7], 0
    mov  dword [A8], 0
    mov  dword [A9], 0x00CC0020         ; SRCCOPY
    call BitBlt
    mov  rcx, rbx
    lea  rdx, [L(0)]
    call EndPaint
    jmp  .zero

.click:                                 ; what was clicked? else move the window
    movsx eax, r12w
    cvtsi2ss xmm0, eax
    divss xmm0, [g_scale]
    mov  eax, r12d
    shr  eax, 16
    movsx eax, ax
    cvtsi2ss xmm1, eax
    divss xmm1, [g_scale]
    call hit_test
    test eax, eax
    js   .drag
    call do_hit
    mov  rcx, rbx
    xor  edx, edx
    xor  r8d, r8d
    call InvalidateRect
    jmp  .zero
.drag:
    call ReleaseCapture
    mov  rcx, rbx
    mov  edx, WM_NCLBUTTONDOWN
    mov  r8d, 2                         ; HTCAPTION
    xor  r9d, r9d
    call SendMessageW
    jmp  .zero

.cursor:                                ; a pointing hand over clickable things
    cmp  r12w, 1                        ; HTCLIENT
    jne  .default
    lea  rcx, [L(80)]
    call GetCursorPos
    mov  rcx, rbx
    lea  rdx, [L(80)]
    call ScreenToClient
    cvtsi2ss xmm0, dword [L(80)]
    divss xmm0, [g_scale]
    cvtsi2ss xmm1, dword [L(84)]
    divss xmm1, [g_scale]
    call hit_test
    mov  edx, 32512                     ; IDC_ARROW
    test eax, eax
    js   .set_cursor
    mov  edx, 32649                     ; IDC_HAND
.set_cursor:
    xor  ecx, ecx
    call LoadCursorW
    mov  rcx, rax
    call SetCursor
    jmp  .one

.timer:
    mov  rcx, rbx
    mov  rdx, rdi
    call KillTimer
    cmp  edi, 1
    jne  .timer2
    mov  dword [g_toastOn], 0           ; 1: the message has been read
    mov  rcx, rbx
    xor  edx, edx
    xor  r8d, r8d
    call InvalidateRect
    call relieve
    jmp  .zero
.timer2:
    cmp  edi, 2
    jne  .timer3
    mov  ecx, [g_schedMoment]           ; 2: clicks have settled: schedule
    call apply_schedule
    mov  edx, eax
    lea  rcx, [g_msg]
    call toast
    jmp  .zero
.timer3:
    call relieve                        ; 3: started up
    jmp  .zero

.key:                                   ; Esc goes back from editing
    cmp  edi, VK_ESCAPE
    jne  .zero
    cmp  dword [g_screen], 0
    je   .zero
    call act_back
    mov  rcx, rbx
    xor  edx, edx
    xor  r8d, r8d
    call InvalidateRect
    jmp  .zero

.dpi:                                   ; moved to a screen with another scale:
    movzx ecx, di                       ; redraw everything at its DPI, at the
    call set_scale                      ; size and place Windows suggests
    call make_bits
    call refit_fields
    mov  rcx, rbx
    xor  edx, edx
    mov  r8d, [r12]
    mov  r9d, [r12 + 4]
    mov  eax, [r12 + 8]
    sub  eax, r8d
    mov  [A5], eax
    mov  eax, [r12 + 12]
    sub  eax, r9d
    mov  [A6], eax
    mov  dword [A7], 0x14               ; SWP_NOZORDER | SWP_NOACTIVATE
    call SetWindowPos
    mov  rcx, rbx
    xor  edx, edx
    xor  r8d, r8d
    call InvalidateRect
    jmp  .zero

.ctlcolor:                              ; the text boxes: dark text on white
    mov  rcx, rdi
    mov  edx, 0x002A1F1B
    call SetTextColor
    mov  rcx, rdi
    mov  edx, 0x00FFFFFF
    call SetBkColor
    xor  ecx, ecx                       ; WHITE_BRUSH
    call GetStockObject
    jmp  .out

.destroy:
    cmp  dword [g_screen], 0
    je   .save
    call commit_name
.save:
    call save_state
    xor  ecx, ecx
    call PostQuitMessage
.zero:
    xor  eax, eax
.out:
    ENDFUNC

; EditProc: the text boxes; Return adds or renames, Esc goes back
EditProc:
    FUNC 0
    mov  rbx, rcx
    mov  esi, edx
    mov  rdi, r8
    mov  r12, r9
    cmp  esi, WM_KEYDOWN
    jne  .char
    cmp  edi, VK_RETURN
    jne  .escape
    cmp  rbx, [g_fname]
    jne  .add
    call commit_name
    call save_state
    jmp  .redraw
.add:
    call add_from_field
    jmp  .redraw
.escape:
    cmp  edi, VK_ESCAPE
    jne  .pass
    call act_back
.redraw:
    mov  rcx, [hMain]
    xor  edx, edx
    xor  r8d, r8d
    call InvalidateRect
    xor  eax, eax
    jmp  .out
.char:                                  ; no beep for Return and Esc
    cmp  esi, WM_CHAR
    jne  .pass
    cmp  edi, 13
    je   .swallow
    cmp  edi, 10
    je   .swallow
    cmp  edi, 27
    jne  .pass
.swallow:
    xor  eax, eax
    jmp  .out
.pass:
    mov  rcx, [g_oldEdit]
    mov  rdx, rbx
    mov  r8d, esi
    mov  r9, rdi
    mov  [A5], r12
    call CallWindowProcW
.out:
    ENDFUNC

; hit_test(xmm0, xmm1 = point) -> eax = clickable area, or -1 (last drawn wins)
hit_test:
    mov  eax, [g_nhits]
    lea  r9, [g_hits]
.next:
    dec  eax
    js   .none
    imul r10d, eax, 24
    lea  r11, [r9 + r10]
    comiss xmm0, [r11]
    jb   .next
    comiss xmm1, [r11 + 4]
    jb   .next
    movss xmm2, [r11]
    addss xmm2, [r11 + 8]
    comiss xmm0, xmm2
    jae  .next
    movss xmm2, [r11 + 4]
    addss xmm2, [r11 + 12]
    comiss xmm1, xmm2
    jae  .next
    ret
.none:
    mov  eax, -1
    ret

; do_hit(eax = clickable area): run its action with its argument
do_hit:
    sub  rsp, 40
    lea  r9, [g_hits]
    imul r10d, eax, 24
    add  r9, r10
    mov  eax, [r9 + 16]
    mov  ecx, [r9 + 20]
    lea  r10, [act_table]
    call [r10 + rax*8]
    add  rsp, 40
    ret

; hit(xmm0-3 = area, ecx = action, edx = argument): remember a clickable area
hit:
    mov  eax, [g_nhits]
    cmp  eax, MAXHITS
    jae  .full
    lea  r9, [g_hits]
    imul r10d, eax, 24
    add  r9, r10
    movss [r9], xmm0
    movss [r9 + 4], xmm1
    movss [r9 + 8], xmm2
    movss [r9 + 12], xmm3
    mov  [r9 + 16], ecx
    mov  [r9 + 20], edx
    inc  eax
    mov  [g_nhits], eax
.full:
    ret

; ---------------------------------------------------------------------------
; Drawing primitives
; ---------------------------------------------------------------------------

; set_fill(ecx = colour)
set_fill:
    mov  edx, ecx
    mov  rcx, [g_brush]
    jmp  GdipSetSolidFillColor

; fill_rect / fill_oval(xmm0-3)
fill_rect:
    sub  rsp, 56
    movss [rsp + 32], xmm2
    movss [rsp + 40], xmm3
    movaps xmm3, xmm1
    movaps xmm2, xmm0
    mov  rcx, [g_gfx]
    mov  rdx, [g_brush]
    call GdipFillRectangle
    add  rsp, 56
    ret

fill_oval:
    sub  rsp, 56
    movss [rsp + 32], xmm2
    movss [rsp + 40], xmm3
    movaps xmm3, xmm1
    movaps xmm2, xmm0
    mov  rcx, [g_gfx]
    mov  rdx, [g_brush]
    call GdipFillEllipse
    add  rsp, 56
    ret

; stroke_oval(xmm0-3 = box, ecx = colour, xmm4 = line width): a ring inside
; the box
stroke_oval:
    FUNC 32
    movss [L(0)], xmm0
    movss [L(4)], xmm1
    movss [L(8)], xmm2
    movss [L(12)], xmm3
    movss [L(16)], xmm4
    mov  edx, ecx
    mov  rcx, [g_pen]
    call GdipSetPenColor
    mov  rcx, [g_pen]
    movss xmm1, [L(16)]
    call GdipSetPenWidth
    movss xmm4, [L(16)]
    FK   xmm5, 0.5
    mulss xmm5, xmm4
    movss xmm0, [L(8)]
    subss xmm0, xmm4
    movss [A5], xmm0
    movss xmm0, [L(12)]
    subss xmm0, xmm4
    movss [A6], xmm0
    movss xmm2, [L(0)]
    addss xmm2, xmm5
    movss xmm3, [L(4)]
    addss xmm3, xmm5
    mov  rcx, [g_gfx]
    mov  rdx, [g_pen]
    call GdipDrawEllipse
    ENDFUNC

; add_arc(xmm0-3 = box, xmm4 = start, xmm5 = sweep): onto the shared path
add_arc:
    sub  rsp, 72
    movss [rsp + 32], xmm3
    movss [rsp + 40], xmm4
    movss [rsp + 48], xmm5
    movaps xmm3, xmm2
    movaps xmm2, xmm1
    movaps xmm1, xmm0
    mov  rcx, [g_path]
    call GdipAddPathArc
    add  rsp, 72
    ret

; rrect_path(xmm0-3 = rect, xmm4 = corner radius): the shared path becomes a
; rounded rectangle
rrect_path:
    FUNC 32
    movss [L(0)], xmm0
    movss [L(4)], xmm1
    movss [L(8)], xmm2
    movss [L(12)], xmm3
    addss xmm4, xmm4
    movss [L(16)], xmm4                 ; corner diameter
    mov  rcx, [g_path]
    call GdipResetPath
    movss xmm0, [L(0)]                  ; top left
    movss xmm1, [L(4)]
    movss xmm2, [L(16)]
    movss xmm3, xmm2
    FI   xmm4, 180
    FI   xmm5, 90
    call add_arc
    movss xmm0, [L(0)]                  ; top right
    addss xmm0, [L(8)]
    subss xmm0, [L(16)]
    movss xmm1, [L(4)]
    movss xmm2, [L(16)]
    movss xmm3, xmm2
    FI   xmm4, 270
    FI   xmm5, 90
    call add_arc
    movss xmm0, [L(0)]                  ; bottom right
    addss xmm0, [L(8)]
    subss xmm0, [L(16)]
    movss xmm1, [L(4)]
    addss xmm1, [L(12)]
    subss xmm1, [L(16)]
    movss xmm2, [L(16)]
    movss xmm3, xmm2
    xorps xmm4, xmm4
    FI   xmm5, 90
    call add_arc
    movss xmm0, [L(0)]                  ; bottom left
    movss xmm1, [L(4)]
    addss xmm1, [L(12)]
    subss xmm1, [L(16)]
    movss xmm2, [L(16)]
    movss xmm3, xmm2
    FI   xmm4, 90
    FI   xmm5, 90
    call add_arc
    mov  rcx, [g_path]
    call GdipClosePathFigure
    ENDFUNC

; rrect_fill(xmm0-4), rrect_clip(xmm0-4)
rrect_fill:
    sub  rsp, 40
    call rrect_path
    mov  rcx, [g_gfx]
    mov  rdx, [g_brush]
    mov  r8, [g_path]
    call GdipFillPath
    add  rsp, 40
    ret

rrect_clip:
    sub  rsp, 40
    call rrect_path
    mov  rcx, [g_gfx]
    mov  rdx, [g_path]
    xor  r8d, r8d                       ; CombineModeReplace
    call GdipSetClipPath
    add  rsp, 40
    ret

; box(xmm0-3 = rect, xmm4 = radius, ecx = fill, edx = border colour or 0,
;     r8d = border width x 10): a rounded box, its border inside its edge
box:
    FUNC 32
    movss [L(0)], xmm0
    movss [L(4)], xmm1
    movss [L(8)], xmm2
    movss [L(12)], xmm3
    movss [L(16)], xmm4
    mov  r12d, edx
    mov  r13d, r8d
    call set_fill
    movss xmm0, [L(0)]
    movss xmm1, [L(4)]
    movss xmm2, [L(8)]
    movss xmm3, [L(12)]
    movss xmm4, [L(16)]
    call rrect_fill
    test r12d, r12d
    jz   .done
    mov  rcx, [g_pen]
    mov  edx, r12d
    call GdipSetPenColor
    cvtsi2ss xmm1, r13d
    FI   xmm0, 10
    divss xmm1, xmm0
    movss [L(20)], xmm1
    mov  rcx, [g_pen]
    call GdipSetPenWidth
    movss xmm5, [L(20)]                 ; width
    FK   xmm4, 0.5
    mulss xmm4, xmm5                    ; half of it
    movss xmm0, [L(0)]
    addss xmm0, xmm4
    movss xmm1, [L(4)]
    addss xmm1, xmm4
    movss xmm2, [L(8)]
    subss xmm2, xmm5
    movss xmm3, [L(12)]
    subss xmm3, xmm5
    movss xmm5, [L(16)]
    subss xmm5, xmm4
    movss xmm4, xmm5
    call rrect_path
    mov  rcx, [g_gfx]
    mov  rdx, [g_pen]
    mov  r8, [g_path]
    call GdipDrawPath
.done:
    ENDFUNC

; shadow(xmm0-3 = rect, xmm4 = radius, ecx = colour, edx = alpha of a layer):
; a soft shadow below the shape, as rings of faint, growing copies
shadow:
    FUNC 32
    movss [L(0)], xmm0
    movss [L(4)], xmm1
    movss [L(8)], xmm2
    movss [L(12)], xmm3
    movss [L(16)], xmm4
    and  ecx, 0x00FFFFFF
    shl  edx, 24
    or   ecx, edx
    call set_fill
    mov  r12d, 1
.layer:
    cvtsi2ss xmm5, r12d
    FK   xmm4, 1.6
    mulss xmm5, xmm4                    ; how far this layer spreads
    FK   xmm4, 3.0                      ; and the shadow falls a little down
    movss xmm0, [L(0)]
    subss xmm0, xmm5
    movss xmm1, [L(4)]
    subss xmm1, xmm5
    addss xmm1, xmm4
    movss xmm2, [L(8)]
    addss xmm2, xmm5
    addss xmm2, xmm5
    movss xmm3, [L(12)]
    addss xmm3, xmm5
    addss xmm3, xmm5
    movss xmm4, [L(16)]
    addss xmm4, xmm5
    call rrect_fill
    inc  r12d
    cmp  r12d, 5
    jbe  .layer
    ENDFUNC

; text(rcx = string, r8d = length or -1, edx = style, xmm0, xmm1 = top left)
text:
    FUNC 32
    mov  rbx, rcx
    mov  esi, r8d
    mov  edi, edx
    imul eax, edi, STYLE_SIZE
    lea  r12, [style_defs]
    add  r12, rax
    movss [L(0)], xmm0
    FK   xmm2, 0.12                     ; Segoe UI sits a little low in its box
    mulss xmm2, [r12 + 8]
    subss xmm1, xmm2
    movss [L(4)], xmm1
    mov  dword [L(8)], 0
    mov  dword [L(12)], 0
    mov  ecx, [r12 + 16]
    call set_fill
    mov  rcx, [g_gfx]
    mov  rdx, rbx
    mov  r8d, esi
    lea  rax, [g_fonts]
    mov  r9, [rax + rdi*8]
    lea  rax, [L(0)]
    mov  [A5], rax
    mov  rax, [g_fmt]
    mov  [A6], rax
    mov  rax, [g_brush]
    mov  [A7], rax
    call GdipDrawString
    ENDFUNC

; textw(rcx = string, r8d = length or -1, edx = style) -> xmm0 = width,
; xmm1 = height
textw:
    FUNC 32
    mov  rbx, rcx
    mov  esi, r8d
    mov  edi, edx
    xorps xmm0, xmm0
    movups [L(0)], xmm0
    movups [L(16)], xmm0
    mov  rcx, [g_gfx]
    mov  rdx, rbx
    mov  r8d, esi
    lea  rax, [g_fonts]
    mov  r9, [rax + rdi*8]
    lea  rax, [L(0)]
    mov  [A5], rax
    mov  rax, [g_fmt]
    mov  [A6], rax
    lea  rax, [L(16)]
    mov  [A7], rax
    mov  qword [A8], 0
    mov  qword [A9], 0
    call GdipMeasureString
    movss xmm0, [L(24)]
    movss xmm1, [L(28)]
    ENDFUNC

; textc(rcx, r8d, edx, xmm0 = centre x, xmm1 = top)
textc:
    FUNC 16
    mov  rbx, rcx
    mov  esi, r8d
    mov  edi, edx
    movss [L(0)], xmm0
    movss [L(4)], xmm1
    call textw
    FK   xmm1, 0.5
    mulss xmm0, xmm1
    movss xmm2, [L(0)]
    subss xmm2, xmm0
    movaps xmm0, xmm2
    movss xmm1, [L(4)]
    mov  rcx, rbx
    mov  r8d, esi
    mov  edx, edi
    call text
    ENDFUNC

; symbol(rcx = icon, edx = colour, xmm0-3 = box, xmm4 = size): one of our
; vector icons, 1.3 x size across, centred in the box
symbol:
    FUNC 48
    mov  rbx, rcx
    mov  r12d, edx
    FK   xmm5, 1.3
    mulss xmm4, xmm5                    ; side
    FK   xmm5, 0.5
    subss xmm2, xmm4
    mulss xmm2, xmm5
    addss xmm2, xmm0                    ; left
    subss xmm3, xmm4
    mulss xmm3, xmm5
    addss xmm3, xmm1                    ; top
    FI   xmm5, 24
    divss xmm4, xmm5                    ; scale
    movss [L(0)], xmm2
    movss [L(4)], xmm3
    movss [L(8)], xmm4
    mov  rcx, [g_gfx]
    lea  rdx, [L(12)]
    call GdipSaveGraphics
    mov  rcx, [g_gfx]
    movss xmm1, [L(0)]
    movss xmm2, [L(4)]
    xor  r9d, r9d
    call GdipTranslateWorldTransform
    mov  rcx, [g_gfx]
    movss xmm1, [L(8)]
    movss xmm2, [L(8)]
    xor  r9d, r9d
    call GdipScaleWorldTransform
    mov  rcx, [g_path]
    call GdipResetPath
    mov  esi, r12d
.colour:
    mov  ecx, esi
    call set_fill
    mov  rcx, [g_pen]
    mov  edx, esi
    call GdipSetPenColor
.step:
    mov  eax, [rbx]
    add  rbx, 4
    test eax, eax
    jz   .done
    cmp  eax, 1
    jne  .not_move
    mov  rcx, [g_path]                  ; move: a new figure starts here
    call GdipStartPathFigure
    mov  eax, [rbx]
    mov  [L(16)], eax
    mov  eax, [rbx + 4]
    mov  [L(20)], eax
    add  rbx, 8
    jmp  .step
.not_move:
    cmp  eax, 2
    jne  .not_line
    mov  rcx, [g_path]                  ; line
    movss xmm1, [L(16)]
    movss xmm2, [L(20)]
    movss xmm3, [rbx]
    movss xmm0, [rbx + 4]
    movss [A5], xmm0
    mov  eax, [rbx]
    mov  [L(16)], eax
    mov  eax, [rbx + 4]
    mov  [L(20)], eax
    add  rbx, 8
    call GdipAddPathLine
    jmp  .step
.not_line:
    cmp  eax, 3
    jne  .not_curve
    mov  rcx, [g_path]                  ; curve
    movss xmm1, [L(16)]
    movss xmm2, [L(20)]
    movss xmm3, [rbx]
    movss xmm0, [rbx + 4]
    movss [A5], xmm0
    movss xmm0, [rbx + 8]
    movss [A6], xmm0
    movss xmm0, [rbx + 12]
    movss [A7], xmm0
    movss xmm0, [rbx + 16]
    movss [A8], xmm0
    movss xmm0, [rbx + 20]
    movss [A9], xmm0
    mov  eax, [rbx + 16]
    mov  [L(16)], eax
    mov  eax, [rbx + 20]
    mov  [L(20)], eax
    add  rbx, 24
    call GdipAddPathBezier
    jmp  .step
.not_curve:
    cmp  eax, 4
    jne  .not_close
    mov  rcx, [g_path]
    call GdipClosePathFigure
    jmp  .step
.not_close:
    cmp  eax, 5
    jne  .not_arc
    mov  rcx, [g_path]
    call GdipStartPathFigure
    movss xmm0, [rbx]
    movss xmm1, [rbx + 4]
    movss xmm2, [rbx + 8]
    movss xmm3, [rbx + 12]
    movss xmm4, [rbx + 16]
    movss xmm5, [rbx + 20]
    add  rbx, 24
    call add_arc
    jmp  .step
.not_arc:
    cmp  eax, 6
    jne  .not_oval
    mov  rcx, [g_path]
    movss xmm1, [rbx]
    movss xmm2, [rbx + 4]
    movss xmm3, [rbx + 8]
    movss xmm0, [rbx + 12]
    movss [A5], xmm0
    add  rbx, 16
    call GdipAddPathEllipse
    jmp  .step
.not_oval:
    cmp  eax, 7
    jne  .not_fill
    mov  rcx, [g_gfx]
    mov  rdx, [g_brush]
    mov  r8, [g_path]
    call GdipFillPath
    mov  rcx, [g_path]
    call GdipResetPath
    jmp  .step
.not_fill:
    cmp  eax, 8
    jne  .not_stroke
    mov  rcx, [g_pen]
    movss xmm1, [rbx]
    add  rbx, 4
    call GdipSetPenWidth
    mov  rcx, [g_gfx]
    mov  rdx, [g_pen]
    mov  r8, [g_path]
    call GdipDrawPath
    mov  rcx, [g_path]
    call GdipResetPath
    jmp  .step
.not_stroke:
    cmp  eax, 9
    jne  .second
    movss xmm0, [rbx]
    movss xmm1, [rbx + 4]
    movss xmm2, [rbx + 8]
    movss xmm3, [rbx + 12]
    movss xmm4, [rbx + 16]
    add  rbx, 20
    call rrect_path
    jmp  .step
.second:                                ; 10: the second colour
    mov  eax, [g_sym2]
    test eax, eax
    jz   .step
    mov  esi, eax
    jmp  .colour
.done:
    mov  rcx, [g_gfx]
    mov  edx, [L(12)]
    call GdipRestoreGraphics
    ENDFUNC

; bubble(rcx = website, r8d = length, xmm0, xmm1 = top left, xmm2 =
; diameter): its first letter in a coloured circle with a white ring
bubble:
    FUNC 32
    mov  rbx, rcx
    mov  esi, r8d
    movss [L(0)], xmm0
    movss [L(4)], xmm1
    movss [L(8)], xmm2
    mov  ecx, C_WHITE
    call set_fill
    movss xmm0, [L(0)]
    movss xmm1, [L(4)]
    movss xmm2, [L(8)]
    movss xmm3, xmm2
    call fill_oval
    xor  edi, edi
    mov  word [L(16)], '?'
    mov  word [L(18)], 0
    test esi, esi
    jz   .colour
    movzx edi, word [rbx]
    mov  ecx, edi
    call CharUpperW
    mov  [L(16)], ax
    and  edi, 7
.colour:
    lea  rax, [site_colors]
    mov  ecx, [rax + rdi*4]
    call set_fill
    FK   xmm5, 2.0
    movss xmm0, [L(0)]
    addss xmm0, xmm5
    movss xmm1, [L(4)]
    addss xmm1, xmm5
    movss xmm2, [L(8)]
    subss xmm2, xmm5
    subss xmm2, xmm5
    movss xmm3, xmm2
    call fill_oval
    lea  rcx, [L(16)]
    mov  r8d, 1
    mov  edx, 6
    call textw
    FK   xmm5, 0.5
    movss xmm2, [L(8)]
    subss xmm2, xmm0
    mulss xmm2, xmm5
    addss xmm2, [L(0)]
    movss xmm3, [L(8)]
    subss xmm3, xmm1
    mulss xmm3, xmm5
    addss xmm3, [L(4)]
    FK   xmm4, 1.3                      ; undo text()'s nudge: the box is
    addss xmm3, xmm4                    ; centred as measured
    movaps xmm0, xmm2
    movaps xmm1, xmm3
    lea  rcx, [L(16)]
    mov  r8d, 1
    mov  edx, 6
    call text
    ENDFUNC

; hill(rcx = shape, xmm0, xmm1 = origin, xmm2, xmm3 = scale): a filled hill
; of curves down to the shape's bottom edge
hill:
    FUNC 96
    mov  rbx, rcx
    movss [L(0)], xmm0
    movss [L(4)], xmm1
    movss [L(8)], xmm2
    movss [L(12)], xmm3
    mov  esi, [rbx + 16]                ; curves
    lea  edi, [rsi + rsi*2 + 1]         ; points
    lea  r12, [L(16)]
    lea  r13, [rbx + 8]                 ; the start point, then the curves'
    lea  r14d, [rsi + rsi*2 + 1]
.point:
    movss xmm0, [r13]
    mulss xmm0, [L(8)]
    addss xmm0, [L(0)]
    movss [r12], xmm0
    movss xmm0, [r13 + 4]
    mulss xmm0, [L(12)]
    addss xmm0, [L(4)]
    movss [r12 + 4], xmm0
    add  r13, 8
    lea  rax, [rbx + 16]                ; after the start point, skip the
    cmp  r13, rax                       ; number of curves
    jne  .advance
    add  r13, 4
.advance:
    add  r12, 8
    dec  r14d
    jnz  .point
    mov  rcx, [g_path]
    call GdipResetPath
    mov  rcx, [g_path]
    lea  rdx, [L(16)]
    mov  r8d, edi
    call GdipAddPathBeziers
    mov  rcx, [g_path]                  ; down the right edge and back along
    movss xmm1, [rbx]                   ; the bottom
    mulss xmm1, [L(8)]
    addss xmm1, [L(0)]
    movss xmm2, [rbx + 4]
    mulss xmm2, [L(12)]
    addss xmm2, [L(4)]
    movss xmm3, [L(0)]
    movss [A5], xmm2
    call GdipAddPathLine
    mov  rcx, [g_path]
    call GdipClosePathFigure
    mov  rcx, [g_gfx]
    mov  rdx, [g_brush]
    mov  r8, [g_path]
    call GdipFillPath
    ENDFUNC

; ---------------------------------------------------------------------------
; The view
; ---------------------------------------------------------------------------

; render: everything, top to bottom, into the off-screen picture
render:
    FUNC 0
    mov  rcx, [memDC]
    lea  rdx, [g_gfx]
    call GdipCreateFromHDC
    mov  rcx, [g_gfx]
    mov  edx, 4                         ; SmoothingModeAntiAlias
    call GdipSetSmoothingMode
    mov  rcx, [g_gfx]
    mov  edx, 4                         ; PixelOffsetModeHalf
    call GdipSetPixelOffsetMode
    mov  rcx, [g_gfx]
    mov  edx, 5                         ; TextRenderingHintClearTypeGridFit
    call GdipSetTextRenderingHint
    mov  rcx, [g_gfx]
    movss xmm1, [g_scale]
    movss xmm2, [g_scale]
    xor  r9d, r9d
    call GdipScaleWorldTransform
    mov  dword [g_nhits], 0
    call draw_header
    mov  ecx, C_CREAM
    call set_fill
    RECTI 0, 160, 640, 288
    call fill_rect
    cmp  dword [g_screen], 0
    jne  .edit
    call draw_home
    jmp  .bar
.edit:
    call draw_edit
.bar:
    call draw_bar
    cmp  dword [g_toastOn], 0
    je   .rate
    call draw_toast
    jmp  .done
.rate:
    cmp  dword [g_rateOn], 0
    je   .done
    call draw_rate
.done:
    mov  rcx, [g_gfx]
    call GdipDeleteGraphics
    ENDFUNC

; palette_index -> eax: 0 morning, 1 afternoon, 2 evening, 3 night
; (MINORA_HOUR overrides the clock, for the design shots)
palette_index:
    FUNC 32
    lea  rcx, [szHourEnv]
    lea  rdx, [L(0)]
    mov  r8d, 8
    call GetEnvironmentVariableW
    test eax, eax
    jz   .clock
    lea  rcx, [L(0)]
    call wtoi
    jmp  .hour
.clock:
    lea  rcx, [L(0)]
    call GetLocalTime
    movzx eax, word [L(8)]
.hour:
    mov  ecx, 3
    cmp  eax, 5
    jb   .pick
    xor  ecx, ecx
    cmp  eax, 12
    jb   .pick
    mov  ecx, 1
    cmp  eax, 17
    jb   .pick
    mov  ecx, 2
    cmp  eax, 21
    jb   .pick
    mov  ecx, 3
.pick:
    mov  eax, ecx
    ENDFUNC

; the sky: colours follow the time of day; stars, fireflies, hills, greeting
draw_header:
    FUNCX 32
    call palette_index
    mov  r15d, eax
    imul eax, eax, PAL_SIZE
    lea  rbx, [palettes]
    add  rbx, rax
    lea  rcx, [grad_p1]
    lea  rdx, [grad_p2]
    mov  r8d, [rbx]
    mov  r9d, [rbx + 8]
    mov  dword [A5], 3                  ; WrapModeTileFlipXY
    lea  rax, [L(0)]
    mov  [A6], rax
    call GdipCreateLineBrush
    mov  rcx, [L(0)]
    mov  rdx, rbx
    lea  r8, [grad_pos]
    mov  r9d, 3
    call GdipSetLinePresetBlend
    mov  rcx, [g_gfx]
    mov  rdx, [L(0)]
    xorps xmm2, xmm2
    xorps xmm3, xmm3
    FI   xmm0, 640
    movss [A5], xmm0
    FI   xmm0, 160
    movss [A6], xmm0
    call GdipFillRectangle
    mov  rcx, [L(0)]
    call GdipDeleteBrush

    cmp  dword [rbx + P_STARS], 0
    je   .orb
    mov  ecx, C_STAR
    call set_fill
    lea  rsi, [stars]
    mov  edi, NSTARS
.star:
    movss xmm6, [rsi]
    movss xmm7, [rsi + 4]
    movss xmm8, [rsi + 8]
    movss xmm0, xmm6
    subss xmm0, xmm8
    movss xmm1, xmm7
    subss xmm1, xmm8
    movss xmm2, xmm8
    addss xmm2, xmm8
    movss xmm3, xmm2
    call fill_oval
    add  rsi, 12
    dec  edi
    jnz  .star

.orb:                                   ; sun or moon, with a glow
    mov  ecx, [rbx + P_ORB]
    and  ecx, 0x00FFFFFF
    or   ecx, 0x2E000000
    call set_fill
    movss xmm6, [rbx + P_ORBX]
    movss xmm7, [rbx + P_ORBY]
    movss xmm8, [rbx + P_ORBR]
    FK   xmm9, 1.7
    mulss xmm9, xmm8
    movss xmm0, xmm6
    subss xmm0, xmm9
    movss xmm1, xmm7
    subss xmm1, xmm9
    movss xmm2, xmm9
    addss xmm2, xmm9
    movss xmm3, xmm2
    call fill_oval
    mov  ecx, [rbx + P_ORB]
    call set_fill
    movss xmm0, xmm6
    subss xmm0, xmm8
    movss xmm1, xmm7
    subss xmm1, xmm8
    movss xmm2, xmm8
    addss xmm2, xmm8
    movss xmm3, xmm2
    call fill_oval

    cmp  dword [rbx + P_STARS], 0       ; minmini: fireflies, after dusk
    je   .hills
    lea  rsi, [flies]
    mov  edi, NFLIES
.fly:
    movss xmm6, [rsi]
    movss xmm7, [rsi + 4]
    mov  ecx, C_FLYGLOW
    call set_fill
    FI   xmm2, 6
    movss xmm0, xmm6
    subss xmm0, xmm2
    movss xmm1, xmm7
    subss xmm1, xmm2
    FI   xmm2, 12
    movss xmm3, xmm2
    call fill_oval
    mov  ecx, C_FLY
    call set_fill
    FK   xmm2, 1.8
    movss xmm0, xmm6
    subss xmm0, xmm2
    movss xmm1, xmm7
    subss xmm1, xmm2
    addss xmm2, xmm2
    movss xmm3, xmm2
    call fill_oval
    add  rsi, 8
    dec  edi
    jnz  .fly

.hills:
    mov  ecx, [rbx + P_HILL1]
    call set_fill
    lea  rcx, [hill_head_back]
    xorps xmm0, xmm0
    xorps xmm1, xmm1
    FK   xmm2, 1.0
    movss xmm3, xmm2
    call hill
    mov  ecx, [rbx + P_HILL2]
    call set_fill
    lea  rcx, [hill_head_front]
    xorps xmm0, xmm0
    xorps xmm1, xmm1
    FK   xmm2, 1.0
    movss xmm3, xmm2
    call hill

    lea  rax, [greetings]
    mov  rcx, [rax + r15*8]
    mov  r8d, -1
    xor  edx, edx
    FI   xmm0, 32
    FI   xmm1, 42
    call text
    lea  rcx, [szCaption]
    mov  r8d, -1
    mov  edx, 1
    FI   xmm0, 34
    FI   xmm1, 84
    call text
    lea  rcx, [ic_sparkles]             ; the brand, top right
    mov  edx, C_GOLD
    RECTI 546, 6, 18, 18
    FI   xmm4, 13
    call symbol
    lea  rcx, [szBrand]
    mov  r8d, -1
    mov  edx, 2
    FI   xmm0, 568
    FI   xmm1, 5
    call text
    lea  rcx, [szFeedback]              ; Feedback: a small light button
    mov  r8d, -1
    mov  edx, 15
    call textw
    FI   xmm1, 24
    addss xmm0, xmm1
    movss xmm6, xmm0                    ; width
    FI   xmm7, 534
    subss xmm7, xmm6                    ; x: ends 12 before the sparkle
    mov  ecx, 0x2EFFFFFF
    call set_fill
    movss xmm0, xmm7
    FI   xmm1, 5
    movss xmm2, xmm6
    FI   xmm3, 22
    FI   xmm4, 11
    call rrect_fill
    lea  rcx, [szFeedback]
    mov  r8d, -1
    mov  edx, 15
    OFF  xmm0, xmm7, 12
    FI   xmm1, 8
    call text
    movss xmm0, xmm7
    FI   xmm1, 3
    movss xmm2, xmm6
    FI   xmm3, 26
    mov  ecx, A_FEEDBACK
    xor  edx, edx
    call hit
    ENDFUNCX 32

; draw_scene(ecx = moment, xmm0, xmm1 = card top left): its little scene
draw_scene:
    FUNCX 16
    imul eax, ecx, 24
    lea  rbx, [scenes]
    add  rbx, rax
    movss xmm6, xmm0
    movss xmm7, xmm1
    mov  ecx, [rbx]
    call set_fill
    movss xmm0, xmm6
    movss xmm1, xmm7
    FI   xmm2, 188
    FI   xmm3, 62
    call fill_rect
    mov  ecx, [rbx + 4]
    call set_fill
    FK   xmm8, 0.854545                 ; 220 x 58 art -> 188 x 62
    FK   xmm9, 1.068966
    movss xmm0, [rbx + 16]
    mulss xmm0, xmm8
    addss xmm0, xmm6
    movss xmm1, [rbx + 20]
    mulss xmm1, xmm9
    addss xmm1, xmm7
    FI   xmm2, 13
    subss xmm0, xmm2
    subss xmm1, xmm2
    FI   xmm2, 26
    movss xmm3, xmm2
    call fill_oval
    mov  ecx, [rbx + 8]
    call set_fill
    lea  rcx, [hill_card1]
    movss xmm0, xmm6
    movss xmm1, xmm7
    movss xmm2, xmm8
    movss xmm3, xmm9
    call hill
    mov  ecx, [rbx + 12]
    call set_fill
    lea  rcx, [hill_card2]
    movss xmm0, xmm6
    movss xmm1, xmm7
    movss xmm2, xmm8
    movss xmm3, xmm9
    call hill
    ENDFUNCX 16

; home: three moment cards
draw_home:
    FUNCX 32
    lea  rcx, [szMoments]
    mov  r8d, -1
    mov  edx, 3
    FI   xmm0, 24
    FI   xmm1, 172
    call text
    xor  r12d, r12d
.card:
    imul eax, r12d, 202
    add  eax, 24
    cvtsi2ss xmm6, eax                  ; card x
    FI   xmm7, 206                      ; card y
    movss xmm0, xmm6
    movss xmm1, xmm7
    FI   xmm2, 188
    FI   xmm3, 214
    mov  ecx, A_EDIT
    mov  edx, r12d
    call hit

    movss xmm0, xmm6                    ; the card, with a soft shadow
    movss xmm1, xmm7
    FI   xmm2, 188
    FI   xmm3, 214
    FI   xmm4, 16
    mov  ecx, C_INK
    mov  edx, 0x07
    call shadow
    mov  ecx, C_WHITE
    call set_fill
    movss xmm0, xmm6
    movss xmm1, xmm7
    FI   xmm2, 188
    FI   xmm3, 214
    FI   xmm4, 16
    call rrect_fill

    movss xmm0, xmm6                    ; its scene, in the rounded top
    movss xmm1, xmm7
    FI   xmm2, 188
    FI   xmm3, 214
    FI   xmm4, 16
    call rrect_clip
    mov  ecx, r12d
    movss xmm0, xmm6
    movss xmm1, xmm7
    call draw_scene
    mov  rcx, [g_gfx]
    call GdipResetClip

    mov  ecx, r12d                      ; name
    call moment_ptr
    lea  rcx, [rax + MOM_NAME]
    mov  r8d, -1
    mov  edx, 4
    OFF  xmm0, xmm6, 14
    OFF  xmm1, xmm7, 74
    call text

    mov  ecx, C_CHIP                    ; edit (pencil)
    call set_fill
    OFF  xmm0, xmm6, 144
    OFF  xmm1, xmm7, 70
    FI   xmm2, 30
    FI   xmm3, 30
    call fill_oval
    lea  rcx, [ic_pencil]
    mov  edx, C_GREY
    OFF  xmm0, xmm6, 144
    OFF  xmm1, xmm7, 70
    FI   xmm2, 30
    FI   xmm3, 30
    FI   xmm4, 12
    call symbol

    mov  ecx, r12d                      ; its websites, as initials
    call sites
    mov  r13d, eax
    mov  r14d, 4
    cmp  r13d, 4
    cmovb r14d, r13d
    xor  r15d, r15d
.bubble:
    cmp  r15d, r14d
    jae  .count
    lea  rax, [g_sites]
    mov  edx, r15d
    shl  rdx, 4
    mov  rcx, [rax + rdx]
    mov  edx, [rax + rdx + 8]
    call host
    mov  rcx, rax
    mov  r8d, edx
    imul eax, r15d, 20
    add  eax, 14
    cvtsi2ss xmm0, eax
    addss xmm0, xmm6
    OFF  xmm1, xmm7, 108
    FI   xmm2, 26
    call bubble
    inc  r15d
    jmp  .bubble
.count:
    lea  rcx, [szNoSites]
    test r13d, r13d
    jz   .label
    lea  rcx, [szOneSite]
    cmp  r13d, 1
    je   .label
    lea  rcx, [g_tmp]
    lea  rdx, [fmtSites]
    mov  r8d, r13d
    call wsprintfW
    lea  rcx, [g_tmp]
.label:
    imul eax, r14d, 20
    add  eax, 14
    test r14d, r14d
    jz   .label_x
    add  eax, 12
.label_x:
    cvtsi2ss xmm0, eax
    addss xmm0, xmm6
    OFF  xmm1, xmm7, 114
    mov  r8d, -1
    mov  edx, 5
    call text

    lea  rcx, [ic_clock]                ; when it opens
    mov  edx, C_GREY
    OFF  xmm0, xmm6, 14
    OFF  xmm1, xmm7, 170
    FI   xmm2, 14
    FI   xmm3, 14
    FI   xmm4, 11
    call symbol
    mov  ecx, r12d
    call when_label
    mov  rcx, rax
    mov  r8d, -1
    mov  edx, 5
    OFF  xmm0, xmm6, 32
    OFF  xmm1, xmm7, 169
    call text

    OFF  xmm0, xmm6, 128                ; play
    OFF  xmm1, xmm7, 154
    FI   xmm2, 46
    FI   xmm3, 46
    FI   xmm4, 23
    mov  ecx, C_ACCENT
    mov  edx, 0x10
    call shadow
    mov  ecx, C_ACCENT
    call set_fill
    OFF  xmm0, xmm6, 128
    OFF  xmm1, xmm7, 154
    FI   xmm2, 46
    FI   xmm3, 46
    call fill_oval
    lea  rcx, [ic_play]
    mov  edx, C_WHITE
    OFF  xmm0, xmm6, 130
    OFF  xmm1, xmm7, 154
    FI   xmm2, 46
    FI   xmm3, 46
    FI   xmm4, 16
    call symbol
    OFF  xmm0, xmm6, 128
    OFF  xmm1, xmm7, 154
    FI   xmm2, 46
    FI   xmm3, 46
    mov  ecx, A_PLAY
    mov  edx, r12d
    call hit

    inc  r12d
    cmp  r12d, NMOMENTS
    jb   .card
    ENDFUNCX 32

; the bar along the bottom: browsers (their own icons), and tabs / window /
; private
draw_bar:
    FUNCX 32
    mov  ecx, C_WHITE
    call set_fill
    RECTI 0, 448, 640, 72
    call fill_rect
    mov  ecx, C_LINE
    call set_fill
    RECTI 0, 448, 640, 1
    call fill_rect
    xor  r12d, r12d                     ; browser
    mov  r13d, 24                       ; x
    xor  r14d, r14d                     ; shown so far
.browser:
    lea  rax, [g_icons]
    mov  rbx, [rax + r12*8]
    test rbx, rbx
    jz   .next
    cmp  r14d, 6
    jae  .modes
    cvtsi2ss xmm6, r13d
    cmp  r12d, [g_browser]
    jne  .icon
    mov  ecx, C_ACCENT_SOFT
    call set_fill
    movss xmm0, xmm6
    FI   xmm1, 462
    FI   xmm2, 44
    FI   xmm3, 44
    call fill_oval
    movss xmm0, xmm6
    FI   xmm1, 462
    FI   xmm2, 44
    FI   xmm3, 44
    mov  ecx, C_ACCENT
    FK   xmm4, 2.0
    call stroke_oval
.icon:
    mov  rcx, [g_gfx]                   ; icons are drawn by plain GDI,
    lea  rdx, [L(0)]                    ; in screen pixels
    call GdipGetDC
    OFF  xmm0, xmm6, 6
    mulss xmm0, [g_scale]
    cvtss2si edx, xmm0
    FI   xmm0, 468
    mulss xmm0, [g_scale]
    cvtss2si r8d, xmm0
    mov  rcx, [L(0)]
    mov  r9, rbx
    mov  eax, [g_iconPx]
    mov  [A5], eax
    mov  [A6], eax
    mov  dword [A7], 0
    mov  qword [A8], 0
    mov  dword [A9], 3                  ; DI_NORMAL
    call DrawIconEx
    mov  rcx, [g_gfx]
    mov  rdx, [L(0)]
    call GdipReleaseDC
    movss xmm0, xmm6
    FI   xmm1, 462
    FI   xmm2, 44
    FI   xmm3, 44
    mov  ecx, A_BROWSER
    mov  edx, r12d
    call hit
    add  r13d, 52
    inc  r14d
.next:
    inc  r12d
    cmp  r12d, NBROWSERS
    jb   .browser

.modes:
    mov  ecx, C_CHIP
    call set_fill
    RECTI 350, 460, 266, 48
    FI   xmm4, 14
    call rrect_fill
    xor  r12d, r12d
.mode:
    imul eax, r12d, 86
    add  eax, 354
    cvtsi2ss xmm6, eax
    xor  r13d, r13d
    cmp  r12d, [g_mode]
    sete r13b
    test r13d, r13d
    jz   .mode_icon
    movss xmm0, xmm6
    FI   xmm1, 464
    FI   xmm2, 86
    FI   xmm3, 40
    FI   xmm4, 10
    mov  ecx, C_INK
    mov  edx, 0x04
    call shadow
    mov  ecx, C_WHITE
    call set_fill
    movss xmm0, xmm6
    FI   xmm1, 464
    FI   xmm2, 86
    FI   xmm3, 40
    FI   xmm4, 10
    call rrect_fill
.mode_icon:
    lea  rax, [mode_icons]
    mov  rcx, [rax + r12*8]
    mov  edx, C_GREY
    test r13d, r13d
    jz   .mode_draw
    mov  edx, C_INK
.mode_draw:
    OFF  xmm0, xmm6, 10
    FI   xmm1, 476
    FI   xmm2, 16
    FI   xmm3, 16
    FI   xmm4, 13
    call symbol
    lea  rax, [mode_labels]
    mov  rcx, [rax + r12*8]
    mov  r8d, -1
    mov  edx, 11
    sub  edx, r13d
    OFF  xmm0, xmm6, 32
    FI   xmm1, 475
    call text
    movss xmm0, xmm6
    FI   xmm1, 464
    FI   xmm2, 86
    FI   xmm3, 40
    mov  ecx, A_MODE
    mov  edx, r12d
    call hit
    inc  r12d
    cmp  r12d, 3
    jb   .mode
    ENDFUNCX 32

; edit a moment: its name, its websites, and when it opens by itself
draw_edit:
    FUNCX 32
    mov  r12d, [g_edit]
    mov  ecx, C_WHITE                   ; back
    call set_fill
    RECTI 24, 174, 34, 34
    call fill_oval
    RECTI 24, 174, 34, 34
    mov  ecx, C_BORDER
    FK   xmm4, 1.5
    call stroke_oval
    lea  rcx, [ic_back]
    mov  edx, C_INK
    RECTI 23, 174, 34, 34
    FI   xmm4, 13
    call symbol
    RECTI 24, 174, 34, 34
    mov  ecx, A_BACK
    xor  edx, edx
    call hit

    RECTI 66, 174, 262, 34              ; the name's box (its text box sits
    FI   xmm4, 10                       ; inside)
    mov  ecx, C_WHITE
    mov  edx, C_BORDER
    mov  r8d, 15
    call box
    cmp  dword [g_shot], 0              ; a picture has no text boxes
    je   .chips_start
    mov  ecx, r12d
    call moment_ptr
    lea  rcx, [rax + MOM_NAME]
    mov  r8d, -1
    mov  edx, 4
    FI   xmm0, 78
    FI   xmm1, 180
    call text

.chips_start:                           ; websites, as chips that wrap
    mov  ecx, r12d
    call sites
    mov  r13d, eax
    test r13d, r13d
    jnz  .chips
    lea  rcx, [szEmptyMoment]
    mov  r8d, -1
    mov  edx, 5
    FI   xmm0, 24
    FI   xmm1, 228
    call text
.chips:
    xor  r14d, r14d
    FI   xmm6, 24                       ; where the next chip goes
    FI   xmm7, 222
.chip:
    cmp  r14d, r13d
    jae  .add
    lea  rax, [g_sites]
    mov  edx, r14d
    shl  rdx, 4
    mov  rcx, [rax + rdx]
    mov  edx, [rax + rdx + 8]
    call host
    mov  rbx, rax
    mov  r15d, edx
    mov  rcx, rbx
    mov  r8d, r15d
    mov  edx, 8
    call textw
    FI   xmm1, 62
    addss xmm0, xmm1
    FI   xmm1, 304
    minss xmm0, xmm1
    movss xmm8, xmm0                    ; chip width
    movss xmm0, xmm6
    addss xmm0, xmm8
    FI   xmm1, 328
    comiss xmm0, xmm1
    jbe  .fits
    FI   xmm1, 24
    comiss xmm6, xmm1
    jbe  .fits
    FI   xmm6, 24                       ; next row
    OFF  xmm7, xmm7, 36
.fits:
    FI   xmm1, 330
    comiss xmm7, xmm1
    ja   .more
    movss xmm0, xmm6
    movss xmm1, xmm7
    movss xmm2, xmm8
    FI   xmm3, 30
    FI   xmm4, 15
    mov  ecx, C_WHITE
    mov  edx, C_BORDER2
    mov  r8d, 10
    call box
    mov  rcx, rbx
    mov  r8d, r15d
    OFF  xmm0, xmm6, 4
    OFF  xmm1, xmm7, 4
    FI   xmm2, 22
    call bubble
    mov  rcx, rbx
    mov  r8d, r15d
    mov  edx, 8
    OFF  xmm0, xmm6, 32
    OFF  xmm1, xmm7, 6
    call text
    lea  rcx, [ic_x]
    mov  edx, C_GREY2
    movss xmm0, xmm6
    addss xmm0, xmm8
    FI   xmm1, 25
    subss xmm0, xmm1
    OFF  xmm1, xmm7, 7
    FI   xmm2, 16
    FI   xmm3, 16
    FI   xmm4, 10
    call symbol
    movss xmm0, xmm6
    addss xmm0, xmm8
    FI   xmm1, 30
    subss xmm0, xmm1
    movss xmm1, xmm7
    FI   xmm2, 30
    FI   xmm3, 30
    mov  ecx, A_REMOVE
    mov  edx, r14d
    call hit
    addss xmm6, xmm8
    OFF  xmm6, xmm6, 6
    inc  r14d
    jmp  .chip
.more:
    lea  rcx, [g_tmp]
    lea  rdx, [fmtMore]
    mov  r8d, r13d
    sub  r8d, r14d
    call wsprintfW
    lea  rcx, [g_tmp]
    mov  r8d, -1
    mov  edx, 5
    FI   xmm0, 26
    FI   xmm1, 372
    call text

.add:                                   ; "Add a website" box + Add
    RECTI 24, 398, 236, 40
    FI   xmm4, 10
    mov  ecx, C_WHITE
    mov  edx, C_BORDER3
    mov  r8d, 15
    call box
    cmp  dword [g_shot], 0
    je   .add_button
    lea  rcx, [szAddHint]
    mov  r8d, -1
    mov  edx, 14
    FI   xmm0, 36
    FI   xmm1, 408
    call text
.add_button:
    mov  ecx, C_NAVY
    call set_fill
    RECTI 268, 398, 60, 40
    FI   xmm4, 10
    call rrect_fill
    lea  rcx, [szAdd]
    mov  r8d, -1
    mov  edx, 12
    FI   xmm0, 298
    FI   xmm1, 409
    call textc
    RECTI 268, 398, 60, 40
    mov  ecx, A_ADD
    xor  edx, edx
    call hit

    lea  rcx, [szOpenIt]                ; when it opens by itself
    mov  r8d, -1
    mov  edx, 3
    FI   xmm0, 348
    FI   xmm1, 172
    call text
    mov  ecx, r12d
    call moment_ptr
    mov  r13d, [rax + MOM_WHEN]
    xor  r14d, r14d                     ; r14d = the chosen row
    cmp  r13d, WHEN_LOGIN
    jne  .not_login
    mov  r14d, 1
.not_login:
    cmp  r13d, WHEN_DAILY
    jne  .not_daily
    mov  r14d, 2
.not_daily:
    mov  r15d, 3                        ; r15d = 2/3/4: 15/30/60 minutes
    cmp  r13d, 2
    jb   .rows
    cmp  r13d, 4
    ja   .rows
    mov  r14d, 3
    mov  r15d, r13d
.rows:
    xor  ebx, ebx
.row:
    imul eax, ebx, 50
    add  eax, 204
    cvtsi2ss xmm7, eax
    xor  esi, esi
    cmp  ebx, r14d
    sete sil
    mov  ecx, C_WHITE
    mov  edx, C_BORDER2
    mov  r8d, 15
    test esi, esi
    jz   .row_box
    mov  ecx, C_SELBG
    mov  edx, C_ACCENT
    mov  r8d, 20
.row_box:
    FI   xmm0, 348
    movss xmm1, xmm7
    FI   xmm2, 268
    FI   xmm3, 44
    FI   xmm4, 12
    call box
    mov  ecx, C_ICONGREY
    test esi, esi
    jz   .row_tile
    mov  ecx, C_ACCENT
.row_tile:
    call set_fill
    FI   xmm0, 357
    OFF  xmm1, xmm7, 9
    FI   xmm2, 26
    FI   xmm3, 26
    FI   xmm4, 8
    call rrect_fill
    lea  rax, [when_icons]
    mov  rcx, [rax + rbx*8]
    mov  edx, C_WHITE
    FI   xmm0, 357
    OFF  xmm1, xmm7, 9
    FI   xmm2, 26
    FI   xmm3, 26
    FI   xmm4, 12
    call symbol
    lea  rax, [when_rows]
    mov  rcx, [rax + rbx*8]
    cmp  ebx, 3
    jne  .row_text
    lea  rax, [every_labels]
    lea  edx, [r15 - 2]
    mov  rcx, [rax + rdx*8]
.row_text:
    mov  r8d, -1
    mov  edx, 9
    FI   xmm0, 392
    OFF  xmm1, xmm7, 13
    call text
    FI   xmm0, 348
    movss xmm1, xmm7
    FI   xmm2, 268
    FI   xmm3, 44
    mov  ecx, A_WHEN
    mov  edx, ebx
    call hit
    cmp  ebx, 2
    jne  .not_time
    mov  ecx, r12d                      ; every day at < 9:00 AM >
    call moment_ptr
    mov  ecx, [rax + MOM_TIME]
    call time_title
    mov  rcx, rax
    mov  r8d, -1
    mov  edx, 13
    FI   xmm0, 553
    OFF  xmm1, xmm7, 13
    call textc
    movss xmm0, xmm7
    FI   xmm1, 494
    mov  ecx, A_TIME
    call stepper
.not_time:
    cmp  ebx, 3
    jne  .row_next
    movss xmm0, xmm7                    ; every < 30 > minutes
    FI   xmm1, 562
    mov  ecx, A_EVERY
    call stepper
.row_next:
    inc  ebx
    cmp  ebx, 4
    jb   .row
    ENDFUNCX 32

; stepper(xmm0 = row top, xmm1 = x of "<", ecx = action): < and > buttons
stepper:
    FUNCX 0
    movss xmm6, xmm0
    movss xmm7, xmm1
    mov  ebx, ecx
    lea  rcx, [ic_back]
    mov  edx, C_GREY
    movss xmm0, xmm7
    OFF  xmm1, xmm6, 8
    FI   xmm2, 22
    FI   xmm3, 28
    FI   xmm4, 11
    call symbol
    FI   xmm1, 4
    movss xmm0, xmm7
    subss xmm0, xmm1
    movss xmm1, xmm6
    FI   xmm2, 30
    FI   xmm3, 44
    mov  ecx, ebx
    mov  edx, -1
    call hit
    lea  rcx, [ic_fwd]
    mov  edx, C_GREY
    FI   xmm0, 590
    OFF  xmm1, xmm6, 8
    FI   xmm2, 22
    FI   xmm3, 28
    FI   xmm4, 11
    call symbol
    FI   xmm0, 586
    movss xmm1, xmm6
    FI   xmm2, 30
    FI   xmm3, 44
    mov  ecx, ebx
    mov  edx, 1
    call hit
    ENDFUNCX 0

; a short message above the bottom bar
draw_toast:
    FUNCX 16
    lea  rcx, [g_toastText]
    mov  r8d, -1
    mov  edx, 7
    call textw
    FI   xmm1, 54
    addss xmm0, xmm1
    FI   xmm1, 600
    minss xmm0, xmm1
    movss xmm6, xmm0                    ; width
    FI   xmm7, 640
    subss xmm7, xmm6
    FK   xmm1, 0.5
    mulss xmm7, xmm1                    ; x
    movss xmm0, xmm7
    FI   xmm1, 392
    movss xmm2, xmm6
    FI   xmm3, 40
    FI   xmm4, 20
    mov  ecx, C_INK
    mov  edx, 0x0A
    call shadow
    mov  ecx, C_INK
    cmp  dword [g_toastErr], 0
    je   .fill
    mov  ecx, C_ERR
.fill:
    call set_fill
    movss xmm0, xmm7
    FI   xmm1, 392
    movss xmm2, xmm6
    FI   xmm3, 40
    FI   xmm4, 20
    call rrect_fill
    lea  rcx, [ic_ok]
    mov  edx, C_GREEN
    mov  eax, C_INK
    cmp  dword [g_toastErr], 0
    je   .icon
    lea  rcx, [ic_err]
    mov  edx, C_ERRFG
    mov  eax, C_ERR
.icon:
    mov  [g_sym2], eax                  ; the mark inside: the toast's colour
    OFF  xmm0, xmm7, 14
    FI   xmm1, 404
    FI   xmm2, 16
    FI   xmm3, 16
    FI   xmm4, 14
    call symbol
    lea  rcx, [g_toastText]
    mov  r8d, -1
    mov  edx, 7
    OFF  xmm0, xmm7, 38
    FI   xmm1, 403
    call text
    ENDFUNCX 16

; draw_rate: "Enjoying Minora? A rating helps others find it." [Not now] [Rate it]
draw_rate:
    FUNCX 16
    RECTI 28, 380, 584, 52
    FI   xmm4, 26
    mov  ecx, C_INK
    mov  edx, 0x0A
    call shadow
    mov  ecx, C_INK
    call set_fill
    RECTI 28, 380, 584, 52
    FI   xmm4, 26
    call rrect_fill
    RECTI 28, 380, 584, 52              ; clicks on the card stay on it
    mov  ecx, A_NONE
    xor  edx, edx
    call hit
    lea  rcx, [ic_sparkles]
    mov  edx, C_GOLD
    RECTI 44, 396, 20, 20
    FI   xmm4, 14
    call symbol
    lea  rcx, [szRateAsk]
    mov  r8d, -1
    mov  edx, 7
    FI   xmm0, 72
    FI   xmm1, 396
    call text
    lea  rcx, [szRateIt]                ; [Rate it]: an orange pill on the right
    mov  r8d, -1
    mov  edx, 12
    call textw
    FI   xmm1, 32
    addss xmm0, xmm1
    movss xmm6, xmm0                    ; its width
    FI   xmm7, 602
    subss xmm7, xmm6                    ; its x
    mov  ecx, C_ACCENT
    call set_fill
    movss xmm0, xmm7
    FI   xmm1, 390
    movss xmm2, xmm6
    FI   xmm3, 32
    FI   xmm4, 16
    call rrect_fill
    lea  rcx, [szRateIt]
    mov  r8d, -1
    mov  edx, 12
    OFF  xmm0, xmm7, 16
    FI   xmm1, 396
    call text
    movss xmm0, xmm7
    FI   xmm1, 386
    movss xmm2, xmm6
    FI   xmm3, 40
    mov  ecx, A_RATE
    xor  edx, edx
    call hit
    lea  rcx, [szNotNow]                ; Not now: light text to its left
    mov  r8d, -1
    mov  edx, 15
    call textw
    movss xmm8, xmm0
    movss xmm9, xmm7
    subss xmm9, xmm8
    FI   xmm1, 16
    subss xmm9, xmm1                    ; its x
    lea  rcx, [szNotNow]
    mov  r8d, -1
    mov  edx, 15
    movss xmm0, xmm9
    FI   xmm1, 397
    call text
    FI   xmm1, 8
    movss xmm0, xmm9
    subss xmm0, xmm1
    FI   xmm1, 386
    movss xmm2, xmm8
    FI   xmm3, 16
    addss xmm2, xmm3
    FI   xmm3, 40
    mov  ecx, A_LATER
    xor  edx, edx
    call hit
    ENDFUNCX 16

; save_png: the off-screen picture to the --shot file -> eax = 0, or
; 100 + GDI+ status if the picture couldn't be made, 200 + it if not saved
save_png:
    FUNC 16
    mov  qword [L(0)], 0
    mov  ecx, [g_cw]
    mov  edx, [g_ch]
    mov  r8d, ecx
    shl  r8d, 2
    mov  r9d, 0x00022009                ; PixelFormat32bppRGB
    mov  rax, [g_bits]
    mov  [A5], rax
    lea  rax, [L(0)]
    mov  [A6], rax
    call GdipCreateBitmapFromScan0
    test eax, eax
    jz   .made
    add  eax, 100
    jmp  .out
.made:
    mov  rcx, [L(0)]
    mov  rdx, [g_shotPath]
    lea  r8, [clsidPng]
    xor  r9d, r9d
    call GdipSaveImageToFile
    mov  ebx, eax
    mov  rcx, [L(0)]
    call GdipDisposeImage
    lea  eax, [rbx + 200]
    test ebx, ebx
    jnz  .out
    xor  eax, eax
.out:
    ENDFUNC

; ---------------------------------------------------------------------------
; Actions (ecx = argument)
; ---------------------------------------------------------------------------
act_play:
    FUNC 0
    call open_moment
    mov  ebx, eax
    test eax, eax
    jnz  .told
    call count_open                     ; worked: maybe ask for a rating,
    call rate_check                     ; shown once the message has gone
.told:
    mov  edx, ebx
    lea  rcx, [g_msg]
    call toast
    ENDFUNC

; act_rate: open Minora's review page in the Microsoft Store; never ask again
act_rate:
    FUNC 16
    mov  dword [g_rateOn], 0
    lea  rcx, [g_vname]
    lea  rdx, [szVRate]
    call lstrcpyW
    mov  dword [L(0)], 3
    lea  rcx, [L(0)]
    call reg_set_dw
    lea  rcx, [szRateUrl]
    xor  edx, edx
    call launch
    ENDFUNC

; act_later: "Not now" (it asks again after more opens, at most 3 times)
act_later:
    mov  dword [g_rateOn], 0
    ret

; act_feedback: the feedback page on the website
act_feedback:
    FUNC 0
    lea  rcx, [szFeedbackUrl]
    xor  edx, edx
    call launch
    ENDFUNC

; act_none: a click on the rating card itself, between its buttons
act_none:
    ret

act_edit:
    FUNC 0
    mov  ebx, ecx
    mov  [g_edit], ebx
    mov  dword [g_screen], 1
    cmp  qword [g_fname], 0
    jne  .have
    call fields_make
.have:
    mov  ecx, ebx
    call moment_ptr
    lea  rdx, [rax + MOM_NAME]
    mov  rcx, [g_fname]
    call SetWindowTextW
    mov  rcx, [g_fadd]
    lea  rdx, [szEmpty]
    call SetWindowTextW
    cmp  dword [g_shot], 0
    jne  .done
    mov  rcx, [g_fname]
    mov  edx, 5                         ; SW_SHOW
    call ShowWindow
    mov  rcx, [g_fadd]
    mov  edx, 5
    call ShowWindow
    mov  rcx, [g_fadd]
    call SetFocus
.done:
    ENDFUNC

act_back:
    FUNC 0
    call commit_name
    mov  dword [g_screen], 0
    cmp  qword [g_fname], 0
    je   .save
    mov  rcx, [g_fname]
    xor  edx, edx                       ; SW_HIDE
    call ShowWindow
    mov  rcx, [g_fadd]
    xor  edx, edx
    call ShowWindow
.save:
    call save_state
    mov  rcx, [hMain]
    call SetFocus
    ENDFUNC

act_browser:
    FUNC 0
    mov  [g_browser], ecx
    mov  ebx, ecx
    call save_state
    imul eax, ebx, BSIZE
    lea  rdx, [browsers]
    mov  r8, [rdx + rax + B_SHORT]
    lea  rcx, [g_msg]
    lea  rdx, [fmtBrowser]
    call wsprintfW
    lea  rcx, [g_msg]
    xor  edx, edx
    call toast
    ENDFUNC

act_mode:
    mov  [g_mode], ecx
    jmp  save_state

; act_when(ecx = row): when I tap / at sign-in / every day / every N minutes
act_when:
    FUNC 0
    mov  ebx, ecx
    mov  ecx, [g_edit]
    call moment_ptr
    mov  rsi, rax
    mov  eax, [rsi + MOM_WHEN]
    mov  edx, ebx                       ; rows 0, 1 are the same numbers
    cmp  ebx, 2
    jb   .set
    mov  edx, WHEN_DAILY
    je   .set
    mov  edx, 3                         ; every: keep 15/30/60 if chosen
    cmp  eax, 2
    jb   .set
    cmp  eax, 4
    ja   .set
    mov  edx, eax
.set:
    mov  [rsi + MOM_WHEN], edx
    call sched_later
    ENDFUNC

; act_time(ecx = -1 / +1): half an hour earlier / later
act_time:
    FUNC 0
    mov  ebx, ecx
    mov  ecx, [g_edit]
    call moment_ptr
    mov  rsi, rax
    imul ecx, ebx, 30
    mov  eax, [rsi + MOM_TIME]
    add  eax, ecx
    add  eax, 1440
    xor  edx, edx
    mov  ecx, 1440
    div  ecx
    mov  [rsi + MOM_TIME], edx
    mov  dword [rsi + MOM_WHEN], WHEN_DAILY
    call sched_later
    ENDFUNC

; act_every(ecx = -1 / +1): 15 / 30 / 60 minutes, going round
act_every:
    FUNC 0
    mov  ebx, ecx
    mov  ecx, [g_edit]
    call moment_ptr
    mov  rsi, rax
    mov  eax, [rsi + MOM_WHEN]
    mov  edx, 3
    cmp  eax, 2
    jb   .wrap
    cmp  eax, 4
    ja   .wrap
    lea  edx, [rax + rbx]
.wrap:
    cmp  edx, 2
    jge  .not_low
    mov  edx, 4
.not_low:
    cmp  edx, 4
    jle  .set
    mov  edx, 2
.set:
    mov  [rsi + MOM_WHEN], edx
    call sched_later
    ENDFUNC

; act_remove(ecx = which website)
act_remove:
    FUNC 0
    mov  ebx, ecx
    mov  ecx, [g_edit]
    call sites
    mov  r12d, eax
    cmp  ebx, r12d
    jae  .done
    lea  rdi, [g_tmpUrls]
    xor  esi, esi
    xor  r13d, r13d
.site:
    cmp  esi, r12d
    jae  .joined
    cmp  esi, ebx
    je   .skip
    test r13d, r13d
    jz   .first
    mov  word [rdi], 10
    add  rdi, 2
.first:
    mov  r13d, 1
    lea  rax, [g_sites]
    mov  edx, esi
    shl  rdx, 4
    mov  r8, [rax + rdx]
    mov  ecx, [rax + rdx + 8]
.copy:
    test ecx, ecx
    jz   .skip
    mov  ax, [r8]
    mov  [rdi], ax
    add  r8, 2
    add  rdi, 2
    dec  ecx
    jmp  .copy
.skip:
    inc  esi
    jmp  .site
.joined:
    mov  word [rdi], 0
    mov  ecx, [g_edit]
    call moment_ptr
    lea  rcx, [rax + MOM_URLS]
    lea  rdx, [g_tmpUrls]
    call lstrcpyW
    call save_state
.done:
    ENDFUNC

act_add:
    jmp  add_from_field

; add_from_field: what's in the website box becomes websites (spaces,
; commas and new lines separate several pasted at once)
add_from_field:
    FUNC 0
    mov  rcx, [g_fadd]
    test rcx, rcx
    jz   .out
    lea  rdx, [g_field]
    mov  r8d, 1024
    call GetWindowTextW
    mov  ecx, [g_edit]
    call moment_ptr
    lea  rdi, [rax + MOM_URLS]
    mov  rcx, rdi
    call lstrlenW
    mov  r12d, eax                      ; its length so far
    lea  rsi, [g_field]
    xor  r13d, r13d                     ; added any?
.token:
    movzx eax, word [rsi]
    test eax, eax
    jz   .done
    call is_sep
    test ecx, ecx
    jz   .word
    add  rsi, 2
    jmp  .token
.word:
    mov  r8, rsi
.word_end:
    movzx eax, word [rsi]
    test eax, eax
    jz   .have_word
    call is_sep
    test ecx, ecx
    jnz  .have_word
    add  rsi, 2
    jmp  .word_end
.have_word:
    mov  r9, rsi
    sub  r9, r8
    shr  r9, 1                          ; its length
    lea  eax, [r12 + r9 + 1]
    cmp  eax, URLS_MAX
    jae  .done
    test r12d, r12d
    jz   .append
    mov  word [rdi + r12*2], 10
    inc  r12d
.append:
    test r9d, r9d
    jz   .appended
    mov  ax, [r8]
    mov  [rdi + r12*2], ax
    add  r8, 2
    inc  r12d
    dec  r9d
    jmp  .append
.appended:
    mov  r13d, 1
    jmp  .token
.done:
    mov  word [rdi + r12*2], 0
    test r13d, r13d
    jz   .clear
    call save_state
.clear:
    mov  rcx, [g_fadd]
    lea  rdx, [szEmpty]
    call SetWindowTextW
.out:
    ENDFUNC

; is_sep(eax = character) -> ecx = 1 if it separates websites (keeps r8)
is_sep:
    lea  r9, [szSeps]
.next:
    movzx ecx, word [r9]
    test ecx, ecx
    jz   .no
    cmp  ecx, eax
    je   .yes
    add  r9, 2
    jmp  .next
.yes:
    mov  ecx, 1
    ret
.no:
    xor  ecx, ecx
    ret

; commit_name: the name box's text becomes the moment's name
commit_name:
    FUNC 0
    mov  rcx, [g_fname]
    test rcx, rcx
    jz   .done
    lea  rdx, [g_field]
    mov  r8d, 64
    call GetWindowTextW
    lea  rsi, [g_field]
.lead:
    cmp  word [rsi], ' '
    jne  .trail
    add  rsi, 2
    jmp  .lead
.trail:
    mov  rcx, rsi
    call lstrlenW
    mov  ecx, eax
.trim:
    test ecx, ecx
    jz   .done                          ; empty: keep the old name
    cmp  word [rsi + rcx*2 - 2], ' '
    jne  .trimmed
    dec  ecx
    jmp  .trim
.trimmed:
    mov  word [rsi + rcx*2], 0
    mov  ecx, [g_edit]
    call moment_ptr
    lea  rcx, [rax + MOM_NAME]
    mov  rdx, rsi
    mov  r8d, 64
    call lstrcpynW
.done:
    ENDFUNC

; fields_make: the two text boxes, made the first time a moment is edited
fields_make:
    FUNC 0
    FI   xmm0, 15                       ; fonts for them, at the screen's DPI
    mulss xmm0, [g_scale]
    cvtss2si eax, xmm0
    neg  eax
    mov  [lf], eax
    mov  dword [lf + 16], 700           ; bold
    mov  byte [lf + 26], 5              ; CLEARTYPE_QUALITY
    lea  rcx, [lf + 28]
    lea  rdx, [szSegoe]
    call lstrcpyW
    lea  rcx, [lf]
    call CreateFontIndirectW
    mov  [g_hfName], rax
    FI   xmm0, 14
    mulss xmm0, [g_scale]
    cvtss2si eax, xmm0
    neg  eax
    mov  [lf], eax
    mov  dword [lf + 16], 600           ; semibold
    lea  rcx, [lf]
    call CreateFontIndirectW
    mov  [g_hfAdd], rax

    RECTI 78, 181, 240, 22
    mov  rcx, [g_hfName]
    call make_edit
    mov  [g_fname], rax
    mov  rcx, rax
    mov  edx, EM_SETLIMITTEXT
    mov  r8d, 60
    xor  r9d, r9d
    call SendMessageW

    RECTI 36, 407, 214, 22
    mov  rcx, [g_hfAdd]
    call make_edit
    mov  [g_fadd], rax
    mov  rcx, rax
    mov  edx, EM_SETCUEBANNER
    mov  r8d, 1                         ; show the hint even while typing
    lea  r9, [szAddHint]
    call SendMessageW
    ENDFUNC

; make_edit(xmm0-3 = place in view units, rcx = font) -> rax = text box
make_edit:
    FUNC 32
    mov  rbx, rcx
    movss xmm5, [g_scale]
    mulss xmm0, xmm5
    cvtss2si eax, xmm0
    mov  [L(0)], eax
    mulss xmm1, xmm5
    cvtss2si eax, xmm1
    mov  [L(4)], eax
    mulss xmm2, xmm5
    cvtss2si eax, xmm2
    mov  [L(8)], eax
    mulss xmm3, xmm5
    cvtss2si eax, xmm3
    mov  [L(12)], eax
    xor  ecx, ecx
    lea  rdx, [szEditClass]
    lea  r8, [szEmpty]
    mov  r9d, 0x40000080                ; WS_CHILD | ES_AUTOHSCROLL
    mov  eax, [L(0)]
    mov  [A5], eax
    mov  eax, [L(4)]
    mov  [A6], eax
    mov  eax, [L(8)]
    mov  [A7], eax
    mov  eax, [L(12)]
    mov  [A8], eax
    mov  rax, [hMain]
    mov  [A9], rax
    mov  qword [A10], 0
    mov  rax, [hInst]
    mov  [A11], rax
    mov  qword [A12], 0
    call CreateWindowExW
    mov  rsi, rax
    mov  rcx, rsi
    mov  edx, WM_SETFONT
    mov  r8, rbx
    xor  r9d, r9d
    call SendMessageW
    mov  rcx, rsi
    mov  edx, EM_SETMARGINS
    mov  r8d, 3                         ; no left or right margin
    xor  r9d, r9d
    call SendMessageW
    mov  rcx, rsi
    mov  rdx, -4                        ; GWLP_WNDPROC
    lea  r8, [EditProc]
    call SetWindowLongPtrW
    mov  [g_oldEdit], rax
    mov  rax, rsi
    ENDFUNC

; toast(rcx = message, edx = 1 for a problem): show it for a few seconds
toast:
    FUNC 0
    mov  esi, edx
    mov  rdx, rcx
    lea  rcx, [g_toastText]
    mov  r8d, 256
    call lstrcpynW
    mov  [g_toastErr], esi
    mov  dword [g_toastOn], 1
    mov  rcx, [hMain]
    mov  edx, 1
    mov  r8d, 3200
    xor  r9d, r9d
    call SetTimer
    mov  rcx, [hMain]
    xor  edx, edx
    xor  r8d, r8d
    call InvalidateRect
    ENDFUNC

; count_open: one more successful open, kept for when to ask for a rating
count_open:
    FUNC 16
    lea  rcx, [g_vname]
    lea  rdx, [szVOpens]
    call lstrcpyW
    mov  dword [L(0)], 0
    lea  rcx, [L(0)]
    call reg_get_dw
    inc  dword [L(0)]
    lea  rcx, [L(0)]
    call reg_set_dw
    ENDFUNC

; rate_check: in the Store version, ask "Enjoying Minora?" after the 3rd,
; 10th and 30th open (counting each ask as soon as it shows), and never once
; "Rate it" has been chosen
rate_check:
    FUNC 16
    cmp  dword [g_packaged], 0
    je   .done
    cmp  dword [g_rateOn], 0
    jne  .done
    lea  rcx, [g_vname]
    lea  rdx, [szVRate]
    call lstrcpyW
    mov  dword [L(0)], 0
    lea  rcx, [L(0)]
    call reg_get_dw
    mov  ebx, [L(0)]                    ; asks so far (3: no more)
    cmp  ebx, 3
    jae  .done
    lea  rcx, [g_vname]
    lea  rdx, [szVOpens]
    call lstrcpyW
    mov  dword [L(4)], 0
    lea  rcx, [L(4)]
    call reg_get_dw
    lea  rax, [rate_at]
    mov  ecx, [rax + rbx*4]
    cmp  [L(4)], ecx
    jb   .done
    mov  dword [g_rateOn], 1
    inc  ebx
    mov  [L(0)], ebx
    lea  rcx, [g_vname]
    lea  rdx, [szVRate]
    call lstrcpyW
    lea  rcx, [L(0)]
    call reg_set_dw
.done:
    ENDFUNC

; set_scale(ecx = DPI): the view's scale, the window's inside, icon size
set_scale:
    FUNC 0
    cvtsi2ss xmm0, ecx
    FI   xmm1, 96
    divss xmm0, xmm1
    movss [g_scale], xmm0
    FI   xmm1, 640
    mulss xmm1, [g_scale]
    cvtss2si eax, xmm1
    mov  [g_cw], eax
    FI   xmm1, 520
    mulss xmm1, [g_scale]
    cvtss2si eax, xmm1
    mov  [g_ch], eax
    FI   xmm1, 32
    mulss xmm1, [g_scale]
    cvtss2si eax, xmm1
    mov  [g_iconPx], eax
    ENDFUNC

; make_bits: the off-screen picture we draw into (32-bit, top-down), at the
; current size; replaces the one before
make_bits:
    FUNC 0
    cmp  qword [memDC], 0
    jne  .dc
    xor  ecx, ecx
    call CreateCompatibleDC
    mov  [memDC], rax
.dc:
    mov  dword [bmi], 40
    mov  eax, [g_cw]
    mov  [bmi + 4], eax
    mov  eax, [g_ch]
    neg  eax
    mov  [bmi + 8], eax
    mov  word [bmi + 12], 1
    mov  word [bmi + 14], 32
    mov  rcx, [memDC]
    lea  rdx, [bmi]
    xor  r8d, r8d
    lea  r9, [g_bits]
    mov  qword [A5], 0
    mov  dword [A6], 0
    call CreateDIBSection
    mov  rbx, rax
    mov  rcx, [memDC]
    mov  rdx, rbx
    call SelectObject
    mov  rcx, [g_dib]
    test rcx, rcx
    jz   .keep
    call DeleteObject
.keep:
    mov  [g_dib], rbx
    ENDFUNC

; refit_fields: after a scale change, make the text boxes again at the new
; size (what was typed in the name is kept; it is saved first)
refit_fields:
    FUNC 0
    cmp  qword [g_fname], 0
    je   .done
    cmp  dword [g_screen], 0
    je   .drop
    call commit_name
.drop:
    mov  rcx, [g_fname]
    call DestroyWindow
    mov  rcx, [g_fadd]
    call DestroyWindow
    mov  rcx, [g_hfName]
    call DeleteObject
    mov  rcx, [g_hfAdd]
    call DeleteObject
    mov  qword [g_fname], 0
    mov  qword [g_fadd], 0
    cmp  dword [g_screen], 0
    je   .done
    mov  ecx, [g_edit]
    call act_edit
.done:
    ENDFUNC

; sched_later: save, and apply the schedule after 0.6 s without clicks
sched_later:
    FUNC 0
    call save_state
    mov  eax, [g_edit]
    mov  [g_schedMoment], eax
    mov  rcx, [hMain]
    mov  edx, 2
    mov  r8d, 600
    xor  r9d, r9d
    call SetTimer
    ENDFUNC

; relieve: hand memory we no longer use back to Windows
relieve:
    FUNC 0
    call GetProcessHeap
    mov  rcx, rax
    xor  edx, edx
    call HeapCompact
    call GetCurrentProcess
    mov  rcx, rax
    mov  rdx, -1
    mov  r8, -1
    call SetProcessWorkingSetSize
    ENDFUNC

; ---------------------------------------------------------------------------
; Moments
; ---------------------------------------------------------------------------

; moment_ptr(ecx = moment) -> rax
moment_ptr:
    imul eax, ecx, MOM_SIZE
    lea  rdx, [g_moments]
    add  rax, rdx
    ret

; sites(ecx = moment) -> eax = how many; g_sites = (start, length) of each
; line, trimmed, without blank lines and # notes
sites:
    FUNC 0
    call moment_ptr
    lea  rsi, [rax + MOM_URLS]
    lea  rdi, [g_sites]
    xor  ebx, ebx
.line:
    movzx eax, word [rsi]
    test eax, eax
    jz   .done
    cmp  eax, ' '
    je   .skip
    cmp  eax, 9
    je   .skip
    cmp  eax, 10
    je   .skip
    cmp  eax, 13
    je   .skip
    mov  r8, rsi                        ; start
.eol:
    movzx eax, word [rsi]
    test eax, eax
    jz   .end
    cmp  eax, 10
    je   .end
    cmp  eax, 13
    je   .end
    add  rsi, 2
    jmp  .eol
.end:
    mov  r9, rsi
.trim:
    cmp  r9, r8
    jbe  .trimmed
    movzx eax, word [r9 - 2]
    cmp  eax, ' '
    je   .trim_one
    cmp  eax, 9
    jne  .trimmed
.trim_one:
    sub  r9, 2
    jmp  .trim
.trimmed:
    cmp  word [r8], '#'
    je   .line
    cmp  ebx, MAXSITES
    jae  .line
    mov  [rdi], r8
    sub  r9, r8
    shr  r9, 1
    mov  [rdi + 8], r9d
    add  rdi, 16
    inc  ebx
    jmp  .line
.skip:
    add  rsi, 2
    jmp  .line
.done:
    mov  eax, ebx
    ENDFUNC

; host(rcx = website, edx = length) -> rax, edx: the part people recognise
; (no scheme, no "www.", nothing after the first /)
host:
    mov  rax, rcx
    mov  r8d, edx
    xor  r9d, r9d
.scheme:
    lea  r10d, [r9 + 2]
    cmp  r10d, r8d
    jae  .www
    cmp  word [rax + r9*2], ':'
    jne  .scheme_next
    cmp  dword [rax + r9*2 + 2], 0x002F002F
    jne  .scheme_next
    lea  r10d, [r9 + 3]
    lea  rax, [rax + r10*2]
    sub  r8d, r10d
    jmp  .www
.scheme_next:
    inc  r9d
    jmp  .scheme
.www:
    cmp  r8d, 4
    jb   .path
    cmp  dword [rax], 0x00770077        ; "ww"
    jne  .path
    cmp  dword [rax + 4], 0x002E0077    ; "w."
    jne  .path
    add  rax, 8
    sub  r8d, 4
.path:
    xor  r9d, r9d
.path_next:
    cmp  r9d, r8d
    jae  .done
    cmp  word [rax + r9*2], '/'
    je   .cut
    inc  r9d
    jmp  .path_next
.cut:
    test r9d, r9d
    jz   .done
    mov  r8d, r9d
.done:
    mov  edx, r8d
    ret

; time_title(ecx = minutes after midnight) -> rax = "9:00 AM" in the user's
; format (the 48 half hours are made the first time one is needed)
time_title:
    FUNC 0
    mov  eax, ecx
    xor  edx, edx
    mov  ecx, 30
    div  ecx
    cmp  eax, 48
    jb   .ok
    xor  eax, eax
.ok:
    mov  ebx, eax
    cmp  dword [g_timesMade], 0
    jne  .have
    call build_times
.have:
    lea  rax, [g_times]
    imul ecx, ebx, 32
    add  rax, rcx
    ENDFUNC

build_times:
    FUNC 16
    lea  rcx, [L(0)]
    call GetLocalTime
    xor  ebx, ebx
.slot:
    mov  eax, ebx
    shr  eax, 1
    mov  [L(8)], ax                     ; wHour
    mov  eax, ebx
    and  eax, 1
    imul eax, eax, 30
    mov  [L(10)], ax                    ; wMinute
    mov  dword [L(12)], 0
    xor  ecx, ecx                       ; the user's locale
    mov  edx, 2                         ; TIME_NOSECONDS
    lea  r8, [L(0)]
    xor  r9d, r9d
    lea  rax, [g_times]
    imul r10d, ebx, 32
    add  rax, r10
    mov  [A5], rax
    mov  dword [A6], 16
    call GetTimeFormatEx
    inc  ebx
    cmp  ebx, 48
    jb   .slot
    mov  dword [g_timesMade], 1
    ENDFUNC

; when_label(ecx = moment) -> rax = short text for the card: "Every day, 8:00 AM"
when_label:
    FUNC 0
    call moment_ptr
    mov  rbx, rax
    mov  eax, [rbx + MOM_WHEN]
    cmp  eax, WHEN_DAILY
    je   .daily
    jb   .short
    xor  eax, eax
.short:
    lea  rdx, [when_short]
    mov  rax, [rdx + rax*8]
    jmp  .done
.daily:
    mov  ecx, [rbx + MOM_TIME]
    call time_title
    lea  rcx, [g_wlabel]
    lea  rdx, [fmtDailyShort]
    mov  r8, rax
    call wsprintfW
    lea  rax, [g_wlabel]
.done:
    ENDFUNC

; ---------------------------------------------------------------------------
; Saved settings: HKEY_CURRENT_USER\Software\Minora
; ---------------------------------------------------------------------------

; vname(rdx = format, r8d = moment): the value's name, into g_vname
vname:
    sub  rsp, 40
    lea  rcx, [g_vname]
    call wsprintfW
    add  rsp, 40
    ret

; reg_get_sz(rcx = where, edx = its size in bytes); unchanged if not saved
reg_get_sz:
    FUNC 16
    mov  rbx, rcx
    mov  esi, edx
    mov  dword [L(0)], 8192
    mov  rcx, HKCU
    lea  rdx, [szKey]
    lea  r8, [g_vname]
    mov  r9d, 2                         ; RRF_RT_REG_SZ
    mov  qword [A5], 0
    lea  rax, [g_regbuf]
    mov  [A6], rax
    lea  rax, [L(0)]
    mov  [A7], rax
    call RegGetValueW
    test eax, eax
    jnz  .done
    mov  rcx, rbx
    lea  rdx, [g_regbuf]
    mov  r8d, esi
    shr  r8d, 1
    call lstrcpynW
.done:
    ENDFUNC

; reg_get_dw(rcx = where); unchanged if not saved
reg_get_dw:
    FUNC 16
    mov  rbx, rcx
    mov  dword [L(0)], 4
    mov  rcx, HKCU
    lea  rdx, [szKey]
    lea  r8, [g_vname]
    mov  r9d, 0x10                      ; RRF_RT_REG_DWORD
    mov  qword [A5], 0
    mov  [A6], rbx
    lea  rax, [L(0)]
    mov  [A7], rax
    call RegGetValueW
    ENDFUNC

; reg_set_sz(rcx = text), reg_set_dw(rcx = where the number is)
reg_set_sz:
    FUNC 0
    mov  rbx, rcx
    call lstrlenW
    lea  eax, [rax*2 + 2]
    mov  rcx, HKCU
    lea  rdx, [szKey]
    lea  r8, [g_vname]
    mov  r9d, 1                         ; REG_SZ
    mov  [A5], rbx
    mov  [A6], eax
    call RegSetKeyValueW
    ENDFUNC

reg_set_dw:
    FUNC 0
    mov  rbx, rcx
    mov  rcx, HKCU
    lea  rdx, [szKey]
    lea  r8, [g_vname]
    mov  r9d, 4                         ; REG_DWORD
    mov  [A5], rbx
    mov  dword [A6], 4
    call RegSetKeyValueW
    ENDFUNC

; load_state: moments, browser and mode (or the first-run moments)
load_state:
    FUNC 16
    xor  ebx, ebx
.moment:
    mov  ecx, ebx
    call moment_ptr
    mov  rsi, rax
    lea  rdi, [first_moments]
    imul eax, ebx, 24
    add  rdi, rax
    lea  rcx, [rsi + MOM_NAME]
    mov  rdx, [rdi]
    call lstrcpyW
    lea  rcx, [rsi + MOM_URLS]
    mov  rdx, [rdi + 8]
    call lstrcpyW
    mov  dword [rsi + MOM_WHEN], 0
    mov  eax, [rdi + 16]
    mov  [rsi + MOM_TIME], eax
    lea  rdx, [fmtVName]                ; then what was saved, if anything
    mov  r8d, ebx
    call vname
    lea  rcx, [rsi + MOM_NAME]
    mov  edx, 128
    call reg_get_sz
    lea  rdx, [fmtVSites]
    mov  r8d, ebx
    call vname
    lea  rcx, [rsi + MOM_URLS]
    mov  edx, 8192
    call reg_get_sz
    lea  rdx, [fmtVWhen]
    mov  r8d, ebx
    call vname
    lea  rcx, [rsi + MOM_WHEN]
    call reg_get_dw
    lea  rdx, [fmtVTime]
    mov  r8d, ebx
    call vname
    lea  rcx, [rsi + MOM_TIME]
    call reg_get_dw
    cmp  dword [rsi + MOM_WHEN], WHEN_DAILY
    jbe  .when_ok
    mov  dword [rsi + MOM_WHEN], 0
.when_ok:
    cmp  dword [rsi + MOM_TIME], 1440
    jb   .time_ok
    mov  dword [rsi + MOM_TIME], 480
.time_ok:
    inc  ebx
    cmp  ebx, NMOMENTS
    jb   .moment

    mov  eax, [g_defaultIdx]            ; browser: saved, else the default
    mov  [g_browser], eax
    lea  rcx, [g_vname]
    lea  rdx, [szVBrowser]
    call lstrcpyW
    mov  dword [L(0)], -1
    lea  rcx, [L(0)]
    call reg_get_dw
    mov  eax, [L(0)]
    cmp  eax, NBROWSERS
    jae  .mode
    imul ecx, eax, PATH_BYTES           ; still installed?
    lea  rdx, [g_paths]
    cmp  word [rdx + rcx], 0
    je   .mode
    mov  [g_browser], eax
.mode:
    lea  rcx, [g_vname]
    lea  rdx, [szVMode]
    call lstrcpyW
    mov  dword [L(0)], 0
    lea  rcx, [L(0)]
    call reg_get_dw
    mov  eax, [L(0)]
    cmp  eax, 3
    jb   .mode_ok
    xor  eax, eax
.mode_ok:
    mov  [g_mode], eax
    ENDFUNC

; save_state: moments and settings
save_state:
    FUNC 0
    xor  ebx, ebx
.moment:
    mov  ecx, ebx
    call moment_ptr
    mov  rsi, rax
    lea  rdx, [fmtVName]
    mov  r8d, ebx
    call vname
    lea  rcx, [rsi + MOM_NAME]
    call reg_set_sz
    lea  rdx, [fmtVSites]
    mov  r8d, ebx
    call vname
    lea  rcx, [rsi + MOM_URLS]
    call reg_set_sz
    lea  rdx, [fmtVWhen]
    mov  r8d, ebx
    call vname
    lea  rcx, [rsi + MOM_WHEN]
    call reg_set_dw
    lea  rdx, [fmtVTime]
    mov  r8d, ebx
    call vname
    lea  rcx, [rsi + MOM_TIME]
    call reg_set_dw
    inc  ebx
    cmp  ebx, NMOMENTS
    jb   .moment
    lea  rcx, [g_vname]
    lea  rdx, [szVBrowser]
    call lstrcpyW
    lea  rcx, [g_browser]
    call reg_set_dw
    lea  rcx, [g_vname]
    lea  rdx, [szVMode]
    call lstrcpyW
    lea  rcx, [g_mode]
    call reg_set_dw
    ENDFUNC

; ---------------------------------------------------------------------------
; Browsers
; ---------------------------------------------------------------------------

; scan_browsers: where each browser is installed (Windows' App Paths), which
; one is the default, and (with g_wantIcons) their icons
scan_browsers:
    FUNC 32
    mov  dword [L(0)], 260              ; the default browser's program
    mov  ecx, 0x1000                    ; ASSOCF_IS_PROTOCOL
    mov  edx, 2                         ; ASSOCSTR_EXECUTABLE
    lea  r8, [szHttpsProto]
    lea  r9, [szOpenVerb]
    lea  rax, [g_defPath]
    mov  [A5], rax
    lea  rax, [L(0)]
    mov  [A6], rax
    call AssocQueryStringW
    xor  r14, r14                       ; r14 = its file name, if known
    test eax, eax
    jnz  .apps
    lea  rcx, [g_defPath]
    call file_name
    mov  r14, rax
.apps:
    mov  ebx, 1
.browser:
    imul eax, ebx, BSIZE
    lea  rsi, [browsers]
    add  rsi, rax
    imul eax, ebx, PATH_BYTES
    lea  rdi, [g_paths]
    add  rdi, rax
    lea  rcx, [g_tmp]
    lea  rdx, [szAppPaths]
    call lstrcpyW
    lea  rcx, [g_tmp]
    mov  rdx, [rsi + B_EXE]
    call lstrcatW
    mov  r12, HKLM
    call app_path
    test eax, eax
    jz   .found
    mov  r12, HKCU
    call app_path
    test eax, eax
    jz   .found
    mov  word [rdi], 0                  ; not listed: is it the default?
    test r14, r14
    jz   .next
    mov  rcx, r14
    mov  rdx, [rsi + B_EXE]
    call lstrcmpiW
    test eax, eax
    jnz  .next
    mov  rcx, rdi
    lea  rdx, [g_defPath]
    call lstrcpyW
.found:
    mov  rcx, rdi
    call unquote
    test r14, r14
    jz   .icon
    mov  rcx, r14
    mov  rdx, [rsi + B_EXE]
    call lstrcmpiW
    test eax, eax
    jnz  .icon
    mov  [g_defaultIdx], ebx
.icon:
    cmp  dword [g_wantIcons], 0
    je   .next
    mov  rcx, rdi
    call load_icon
    lea  rdx, [g_icons]
    mov  [rdx + rbx*8], rax
.next:
    inc  ebx
    cmp  ebx, NBROWSERS
    jb   .browser

    cmp  dword [g_defaultIdx], 0        ; a default we don't list: show it
    jne  .done                          ; as entry 0, "your default browser"
    test r14, r14
    jz   .done
    lea  rcx, [g_paths]
    lea  rdx, [g_defPath]
    call lstrcpyW
    cmp  dword [g_wantIcons], 0
    je   .done
    lea  rcx, [g_paths]
    call load_icon
    mov  [g_icons], rax
.done:
    ENDFUNC

; app_path(r12 = HKLM or HKCU; g_tmp = App Paths key; rdi = into)
; -> eax = 0 if found (helper of scan_browsers; keeps its registers)
app_path:
    sub  rsp, 72
    mov  dword [rsp + 64], PATH_BYTES
    mov  rcx, r12
    lea  rdx, [g_tmp]
    xor  r8d, r8d                       ; the key's default value
    mov  r9d, 2                         ; RRF_RT_REG_SZ
    mov  qword [rsp + 32], 0
    mov  [rsp + 40], rdi
    lea  rax, [rsp + 64]
    mov  [rsp + 48], rax
    call RegGetValueW
    add  rsp, 72
    ret

; file_name(rcx = path) -> rax = after its last backslash
file_name:
    mov  rax, rcx
.next:
    movzx edx, word [rcx]
    test edx, edx
    jz   .done
    add  rcx, 2
    cmp  edx, '\'
    jne  .next
    mov  rax, rcx
    jmp  .next
.done:
    ret

; unquote(rcx = path): "C:\x.exe" -> C:\x.exe
unquote:
    cmp  word [rcx], '"'
    jne  .done
    mov  rdx, rcx
.shift:
    mov  ax, [rdx + 2]
    cmp  ax, '"'
    je   .end
    mov  [rdx], ax
    test ax, ax
    jz   .done
    add  rdx, 2
    jmp  .shift
.end:
    mov  word [rdx], 0
.done:
    ret

; load_icon(rcx = program) -> rax = its icon at our size
load_icon:
    FUNC 16
    mov  qword [L(0)], 0
    xor  edx, edx
    mov  r8d, [g_iconPx]
    mov  r9d, r8d
    lea  rax, [L(0)]
    mov  [A5], rax
    mov  qword [A6], 0
    mov  dword [A7], 1
    mov  dword [A8], 0
    call PrivateExtractIconsW
    mov  rax, [L(0)]
    ENDFUNC

; ---------------------------------------------------------------------------
; Opening
; ---------------------------------------------------------------------------

; build_urls(ecx = moment) -> eax = how many; g_urls = "url\0url\0...\0\0"
; with https:// added where there's no scheme, and " and spaces escaped
build_urls:
    FUNC 0
    call sites
    mov  r12d, eax
    lea  rdi, [g_urls]
    xor  ebx, ebx
.site:
    cmp  ebx, r12d
    jae  .done
    lea  rax, [g_sites]
    mov  edx, ebx
    shl  rdx, 4
    mov  rsi, [rax + rdx]
    mov  r13d, [rax + rdx + 8]
    xor  ecx, ecx                       ; scheme = letters/digits/+-. then ://
.scheme:
    cmp  ecx, r13d
    jae  .prefix
    movzx eax, word [rsi + rcx*2]
    cmp  eax, ':'
    je   .colon
    mov  edx, eax
    or   edx, 0x20
    sub  edx, 'a'
    cmp  edx, 25
    jbe  .scheme_char
    mov  edx, eax
    sub  edx, '0'
    cmp  edx, 9
    jbe  .scheme_char
    cmp  eax, '+'
    je   .scheme_char
    cmp  eax, '-'
    je   .scheme_char
    cmp  eax, '.'
    je   .scheme_char
    jmp  .prefix
.scheme_char:
    inc  ecx
    jmp  .scheme
.colon:
    test ecx, ecx
    jz   .prefix
    lea  edx, [rcx + 3]
    cmp  edx, r13d
    ja   .prefix
    cmp  dword [rsi + rcx*2 + 2], 0x002F002F
    je   .copy
.prefix:
    lea  rdx, [szHttps]
.prefix_char:
    mov  ax, [rdx]
    test ax, ax
    jz   .copy
    mov  [rdi], ax
    add  rdi, 2
    add  rdx, 2
    jmp  .prefix_char
.copy:
    mov  ecx, r13d
.char:
    test ecx, ecx
    jz   .copied
    movzx eax, word [rsi]
    add  rsi, 2
    dec  ecx
    cmp  eax, '"'
    je   .quote
    cmp  eax, ' '
    je   .space
    mov  [rdi], ax
    add  rdi, 2
    jmp  .char
.quote:
    mov  word [rdi], '%'
    mov  dword [rdi + 2], 0x00320032    ; "22"
    add  rdi, 6
    jmp  .char
.space:
    mov  word [rdi], '%'
    mov  dword [rdi + 2], 0x00300032    ; "20"
    add  rdi, 6
    jmp  .char
.copied:
    mov  word [rdi], 0
    add  rdi, 2
    inc  ebx
    jmp  .site
.done:
    mov  word [rdi], 0
    mov  eax, r12d
    ENDFUNC

; args_start(rdx = flag or 0), args_url(rdx = URL) -> rax = past it,
; args_end: build g_args = flag "url" "url" ...
args_start:
    lea  rax, [g_args]
    test rdx, rdx
    jz   .done
.char:
    mov  cx, [rdx]
    test cx, cx
    jz   .space
    mov  [rax], cx
    add  rax, 2
    add  rdx, 2
    jmp  .char
.space:
    mov  word [rax], ' '
    add  rax, 2
.done:
    mov  [g_argp], rax
    ret

args_url:
    mov  rax, [g_argp]
    mov  word [rax], '"'
    add  rax, 2
.char:
    mov  cx, [rdx]
    add  rdx, 2
    test cx, cx
    jz   .end
    mov  [rax], cx
    add  rax, 2
    jmp  .char
.end:
    mov  word [rax], '"'
    mov  word [rax + 2], ' '
    add  rax, 4
    mov  [g_argp], rax
    mov  rax, rdx
    ret

args_end:
    mov  rax, [g_argp]
    lea  rcx, [g_args]
    cmp  rax, rcx
    je   .end
    cmp  word [rax - 2], ' '
    jne  .end
    sub  rax, 2
.end:
    mov  word [rax], 0
    ret

; launch(rcx = program or URL, rdx = arguments or 0) -> eax = 0 if it failed
launch:
    FUNC 0
    mov  r12, rcx
    mov  r13, rdx
    lea  rdi, [sei]
    xor  eax, eax
    mov  ecx, 112
    rep  stosb
    mov  dword [sei], 112
    mov  dword [sei + 4], 0x500         ; SEE_MASK_FLAG_NO_UI | SEE_MASK_NOASYNC
    mov  rax, [hMain]
    mov  [sei + 8], rax
    lea  rax, [szOpenVerb]
    mov  [sei + 16], rax
    mov  [sei + 24], r12
    mov  [sei + 32], r13
    mov  dword [sei + 48], 1            ; SW_SHOWNORMAL
    lea  rcx, [sei]
    call ShellExecuteExW
    ENDFUNC

; open_moment(ecx = moment) -> eax = 1 if it went wrong; g_msg says what
; happened. Tabs: all the URLs in one command line, so they open as tabs of
; one window. New / private window: the browser's own flag first.
open_moment:
    FUNC 16
    call build_urls
    mov  r13d, eax
    test eax, eax
    jnz  .have
    lea  rcx, [g_msg]
    lea  rdx, [szStNothing]
    call lstrcpyW
    mov  eax, 1
    jmp  .out
.have:
    mov  ebx, [g_browser]
    cmp  ebx, NBROWSERS
    jb   .valid
    xor  ebx, ebx
.valid:
    test ebx, ebx
    jz   .default
    imul eax, ebx, PATH_BYTES
    lea  rcx, [g_paths]
    cmp  word [rcx + rax], 0
    je   .missing
    jmp  .named
.default:
    mov  ebx, [g_defaultIdx]
    test ebx, ebx
    jz   .shell
.named:
    imul eax, ebx, BSIZE
    lea  rsi, [browsers]
    add  rsi, rax
    imul eax, ebx, PATH_BYTES
    lea  rdi, [g_paths]
    add  rdi, rax
    mov  r14d, [g_mode]
    cmp  r14d, 3
    jb   .mode_ok
    xor  r14d, r14d
.mode_ok:
    xor  r15d, r15d                     ; the flag
    cmp  r14d, 1
    jne  .not_window
    mov  r15, [rsi + B_NEWWIN]
.not_window:
    cmp  r14d, 2
    jne  .not_private
    mov  r15, [rsi + B_PRIVATE]
.not_private:
    cmp  dword [rsi + B_STYLE], 1
    jne  .all
    test r14d, r14d
    jz   .all

    ; Firefox takes one URL per flag: private, each URL that way; new window,
    ; the first with the flag and the rest as its tabs
    lea  rax, [g_urls]
    mov  [L(0)], rax
    xor  r12d, r12d
.ff:
    mov  rax, [L(0)]
    cmp  word [rax], 0
    je   .opened
    test r12d, r12d
    jz   .ff_flag
    mov  ecx, 1000                      ; let it start up
    call Sleep
    cmp  r14d, 1
    jne  .ff_flag
    xor  edx, edx
    call args_start
.ff_rest:
    mov  rdx, [L(0)]
    cmp  word [rdx], 0
    je   .ff_rest_go
    call args_url
    mov  [L(0)], rax
    jmp  .ff_rest
.ff_rest_go:
    call args_end
    mov  rcx, rdi
    lea  rdx, [g_args]
    call launch
    test eax, eax
    jz   .missing
    jmp  .opened
.ff_flag:
    mov  rdx, r15
    call args_start
    mov  rdx, [L(0)]
    call args_url
    mov  [L(0)], rax
    call args_end
    mov  rcx, rdi
    lea  rdx, [g_args]
    call launch
    test eax, eax
    jz   .missing
    inc  r12d
    jmp  .ff

.all:
    mov  rdx, r15
    call args_start
    lea  rdx, [g_urls]
.all_url:
    cmp  word [rdx], 0
    je   .all_go
    call args_url
    mov  rdx, rax
    jmp  .all_url
.all_go:
    call args_end
    mov  rcx, rdi
    lea  rdx, [g_args]
    call launch
    test eax, eax
    jz   .missing

.opened:
    mov  eax, r14d
    shl  eax, 1
    cmp  r13d, 1
    je   .one
    inc  eax
.one:
    lea  rdx, [opened_fmts]
    mov  rdx, [rdx + rax*8]
    lea  rcx, [g_msg]
    mov  r8d, r13d
    mov  r9, [rsi + B_SHORT]
    call wsprintfW
    xor  eax, eax
    jmp  .out

.shell:                                 ; a default browser we don't know:
    lea  rax, [g_urls]                  ; let Windows open each URL
    mov  [L(0)], rax
    xor  r12d, r12d
.shell_url:
    mov  rcx, [L(0)]
    cmp  word [rcx], 0
    je   .shell_done
    xor  edx, edx
    call launch
    test eax, eax
    jz   .missing
    test r12d, r12d                     ; after the first, give a browser
    jnz  .shell_skip                    ; that is starting up a moment
    cmp  r13d, 1
    je   .shell_skip
    mov  ecx, 1500
    call Sleep
.shell_skip:
    inc  r12d
    mov  rax, [L(0)]
.shell_past:
    add  rax, 2
    cmp  word [rax - 2], 0
    jne  .shell_past
    mov  [L(0)], rax
    jmp  .shell_url
.shell_done:
    lea  rsi, [browsers]
    xor  r14d, r14d
    cmp  dword [g_mode], 0
    je   .opened
    lea  rcx, [g_msg]
    lea  rdx, [fmtFallback]
    mov  r8d, r13d
    mov  r9, [rsi + B_SHORT]
    call wsprintfW
    xor  eax, eax
    jmp  .out

.missing:
    imul eax, ebx, BSIZE
    lea  rsi, [browsers]
    add  rsi, rax
    lea  rcx, [g_msg]
    lea  rdx, [fmtMissing]
    mov  r8, [rsi + B_SHORT]
    call wsprintfW
    mov  eax, 1
.out:
    ENDFUNC

; ---------------------------------------------------------------------------
; Schedules
; ---------------------------------------------------------------------------

; apply_schedule(ecx = moment) -> eax = 1 if it went wrong; g_msg says what
;   at sign-in: a value under HKCU\...\Run runs "Minora.exe --open N"
;   (Store version: the package's startup task, see startup_sync);
;   every N minutes / every day: a task "Minora\Moment N" in Task Scheduler
;   that runs on battery too, and catches up if the PC was asleep.
apply_schedule:
    FUNC 64
    mov  r12d, ecx
    call moment_ptr
    mov  rbx, rax
    mov  r13d, [rbx + MOM_WHEN]
    mov  r14d, [rbx + MOM_TIME]
    lea  r15, [rbx + MOM_NAME]
    lea  rcx, [L(0)]                    ; "Minora 1": the Run value
    lea  rdx, [fmtRunVal]
    lea  r8d, [r12 + 1]
    call wsprintfW
    lea  rcx, [g_task]                  ; "Minora\Moment 1": the task
    lea  rdx, [fmtTask]
    lea  r8d, [r12 + 1]
    call wsprintfW

    mov  rcx, HKCU                      ; first, the old schedule goes
    lea  rdx, [szRunKey]
    lea  r8, [L(0)]
    call RegDeleteKeyValueW
    lea  rcx, [g_cmd]
    lea  rdx, [szSchDelete]
    call lstrcpyW
    lea  rcx, [g_cmd]
    lea  rdx, [g_task]
    call lstrcatW
    lea  rcx, [g_cmd]
    lea  rdx, [szQuote]
    call lstrcatW
    lea  rcx, [g_cmd]
    call run_hidden
    xor  esi, esi                       ; Store version: the sign-in task
    cmp  dword [g_packaged], 0          ; follows every moment's choice
    je   .synced
    call startup_sync
    mov  esi, eax
.synced:

    test r13d, r13d
    jnz  .on
    lea  rcx, [g_msg]
    lea  rdx, [fmtSchedOff]
    mov  r8, r15
    call wsprintfW
    xor  eax, eax
    jmp  .out

.on:
    cmp  r13d, WHEN_LOGIN
    jne  .task
    cmp  dword [g_packaged], 0
    je   .run_key
    cmp  esi, 1
    je   .login_ok
    cmp  esi, -2
    jne  .fail
    lea  rcx, [g_msg]                   ; switched off in Settings
    lea  rdx, [szSignInOff]
    call lstrcpyW
    mov  eax, 1
    jmp  .out
.run_key:
    lea  rcx, [g_cmd]                   ; "...\Minora.exe" --open N
    lea  rdx, [szQuote]
    call lstrcpyW
    lea  rcx, [g_cmd]
    lea  rdx, [exePath]
    call lstrcatW
    lea  rcx, [L(32)]
    lea  rdx, [fmtOpenArg]
    mov  r8d, r12d
    call wsprintfW
    lea  rcx, [g_cmd]
    lea  rdx, [L(32)]
    call lstrcatW
    lea  rcx, [g_cmd]
    call lstrlenW
    lea  eax, [rax*2 + 2]
    mov  rcx, HKCU
    lea  rdx, [szRunKey]
    lea  r8, [L(0)]
    mov  r9d, 1                         ; REG_SZ
    lea  r10, [g_cmd]
    mov  [A5], r10
    mov  [A6], eax
    call RegSetKeyValueW
    test eax, eax
    jnz  .fail
.login_ok:
    lea  rcx, [g_msg]
    lea  rdx, [fmtSchedLogin]
    mov  r8, r15
    call wsprintfW
    xor  eax, eax
    jmp  .out

.task:                                  ; the task, written as XML
    lea  rcx, [g_xml]
    lea  rdx, [xmlHead]
    call lstrcpyW
    cmp  r13d, WHEN_DAILY
    jne  .every
    mov  eax, r14d
    xor  edx, edx
    mov  ecx, 60
    div  ecx
    mov  r8d, eax                       ; hour
    mov  r9d, edx                       ; minute
    lea  rcx, [g_tmp]
    lea  rdx, [xmlDaily]
    call wsprintfW
    jmp  .trigger
.every:
    lea  rax, [interval_min]
    lea  ecx, [r13 - 2]
    mov  r8d, [rax + rcx*4]
    lea  rcx, [g_tmp]
    lea  rdx, [xmlEvery]
    call wsprintfW
.trigger:
    lea  rcx, [g_xml]
    lea  rdx, [g_tmp]
    call lstrcatW
    lea  rcx, [g_xml]
    lea  rdx, [xmlMid]
    call lstrcatW
    lea  rcx, [g_xml]
    lea  rdx, [g_runPath]
    call lstrcatW
    lea  rcx, [g_tmp]
    lea  rdx, [xmlTail]
    mov  r8d, r12d
    call wsprintfW
    lea  rcx, [g_xml]
    lea  rdx, [g_tmp]
    call lstrcatW

    mov  ecx, 260                       ; into a temporary file (UTF-16)
    lea  rdx, [g_tmpPath]
    call GetTempPathW
    lea  rcx, [g_tmpPath]
    lea  rdx, [szTaskFile]
    call lstrcatW
    lea  rcx, [g_tmpPath]
    mov  edx, GENERIC_WRITE
    xor  r8d, r8d
    xor  r9d, r9d
    mov  dword [A5], CREATE_ALWAYS
    mov  dword [A6], 0x80               ; FILE_ATTRIBUTE_NORMAL
    mov  qword [A7], 0
    call CreateFileW
    cmp  rax, -1
    je   .fail
    mov  rsi, rax
    mov  word [L(48)], 0xFEFF           ; byte order mark
    mov  rcx, rsi
    lea  rdx, [L(48)]
    mov  r8d, 2
    lea  r9, [L(56)]
    mov  qword [A5], 0
    call WriteFile
    lea  rcx, [g_xml]
    call lstrlenW
    lea  r8d, [rax*2]
    mov  rcx, rsi
    lea  rdx, [g_xml]
    lea  r9, [L(56)]
    mov  qword [A5], 0
    call WriteFile
    mov  rcx, rsi
    call CloseHandle

    lea  rcx, [g_cmd]                   ; schtasks /Create ... /XML "file"
    lea  rdx, [szSchCreate]
    call lstrcpyW
    lea  rcx, [g_cmd]
    lea  rdx, [g_task]
    call lstrcatW
    lea  rcx, [g_cmd]
    lea  rdx, [szSchXml]
    call lstrcatW
    lea  rcx, [g_cmd]
    lea  rdx, [g_tmpPath]
    call lstrcatW
    lea  rcx, [g_cmd]
    lea  rdx, [szQuote]
    call lstrcatW
    lea  rcx, [g_cmd]
    call run_hidden
    mov  r12d, eax
    lea  rcx, [g_tmpPath]
    call DeleteFileW
    test r12d, r12d
    jnz  .fail

    cmp  r13d, WHEN_DAILY
    jne  .every_msg
    mov  ecx, r14d
    call time_title
    lea  rcx, [g_msg]
    lea  rdx, [fmtSchedDaily]
    mov  r8, r15
    mov  r9, rax
    call wsprintfW
    xor  eax, eax
    jmp  .out
.every_msg:
    lea  rax, [sched_fmts]
    lea  ecx, [r13 - 2]
    mov  rdx, [rax + rcx*8]
    lea  rcx, [g_msg]
    mov  r8, r15
    call wsprintfW
    xor  eax, eax
    jmp  .out
.fail:
    lea  rcx, [g_msg]
    lea  rdx, [szSchedFail]
    call lstrcpyW
    mov  eax, 1
.out:
    ENDFUNC

; startup_sync (Store version) -> eax: 1 = Minora starts at sign-in,
; 0 = it doesn't (no moment asks for it), -2 = Windows has it switched off
; (by the user in Settings, or by policy), -1 = couldn't ask Windows.
; The package declares one startup task, "MinoraSignIn", which starts
; MinoraStart.exe; it is on while any moment is set to "when I sign in".
; Windows.ApplicationModel.StartupTask, through its WinRT interfaces:
;   IStartupTaskStatics: 6 GetForCurrentPackageAsync, 7 GetAsync(id)
;   IAsyncOperation<T>:  6 put_Completed, 7 get_Completed, 8 GetResults
;   IStartupTask:        6 RequestEnableAsync, 7 Disable, 8 get_State
;   StartupTaskState:    0 Disabled, 1 DisabledByUser, 2 Enabled,
;                        3 DisabledByPolicy, 4 EnabledByPolicy
startup_sync:
    FUNC 64
    xor  r12d, r12d                     ; does any moment want sign-in?
    xor  ebx, ebx
.want:
    mov  ecx, ebx
    call moment_ptr
    cmp  dword [rax + MOM_WHEN], WHEN_LOGIN
    jne  .want_next
    mov  r12d, 1
.want_next:
    inc  ebx
    cmp  ebx, NMOMENTS
    jb   .want
    mov  r15d, -1
    xor  eax, eax
    mov  [L(0)], rax                    ; class name
    mov  [L(8)], rax                    ; IStartupTaskStatics
    mov  [L(16)], rax                   ; task id
    mov  [L(24)], rax                   ; GetAsync's operation
    mov  [L(32)], rax                   ; IStartupTask
    mov  [L(48)], rax                   ; RequestEnableAsync's operation
    lea  rcx, [szStartupClass]
    mov  edx, STARTUP_CLASS_LEN
    lea  r8, [L(0)]
    call WindowsCreateString
    test eax, eax
    jnz  .done
    mov  rcx, [L(0)]
    lea  rdx, [iidStartupStatics]
    lea  r8, [L(8)]
    call RoGetActivationFactory
    test eax, eax
    jnz  .done
    lea  rcx, [szTaskId]
    mov  edx, TASK_ID_LEN
    lea  r8, [L(16)]
    call WindowsCreateString
    test eax, eax
    jnz  .done
    mov  rcx, [L(8)]                    ; GetAsync("MinoraSignIn")
    mov  rax, [rcx]
    mov  rdx, [L(16)]
    lea  r8, [L(24)]
    call [rax + 7*8]
    test eax, eax
    jnz  .done
    mov  rcx, [L(24)]
    call wait_async
    cmp  eax, 1
    jne  .done
    mov  rcx, [L(24)]                   ; -> the task
    mov  rax, [rcx]
    lea  rdx, [L(32)]
    call [rax + 8*8]
    test eax, eax
    jnz  .done
    mov  dword [L(40)], 0
    mov  rcx, [L(32)]                   ; its state
    mov  rax, [rcx]
    lea  rdx, [L(40)]
    call [rax + 8*8]
    test eax, eax
    jnz  .done
    mov  eax, [L(40)]
    test r12d, r12d
    jnz  .enable
    xor  r15d, r15d                     ; no moment wants it: off
    cmp  eax, 2
    jne  .done
    mov  rcx, [L(32)]
    mov  rax, [rcx]
    call [rax + 7*8]                    ; Disable()
    jmp  .done
.enable:
    mov  r15d, 1
    cmp  eax, 2
    je   .done
    cmp  eax, 4
    je   .done
    mov  r15d, -2
    test eax, eax                       ; only a plain Disabled can be
    jnz  .done                          ; switched on by the app
    mov  r15d, -1
    mov  rcx, [L(32)]
    mov  rax, [rcx]
    lea  rdx, [L(48)]
    call [rax + 6*8]                    ; RequestEnableAsync()
    test eax, eax
    jnz  .done
    mov  rcx, [L(48)]
    call wait_async
    cmp  eax, 1
    jne  .done
    mov  dword [L(40)], 0
    mov  rcx, [L(48)]                   ; -> the new state
    mov  rax, [rcx]
    lea  rdx, [L(40)]
    call [rax + 8*8]
    test eax, eax
    jnz  .done
    mov  eax, [L(40)]
    mov  r15d, 1
    cmp  eax, 2
    je   .done
    cmp  eax, 4
    je   .done
    mov  r15d, -2
.done:
    lea  rsi, [rel release_slots]       ; let go of what we got
.release:
    movzx eax, byte [rsi]
    test eax, eax
    jz   .strings
    mov  rcx, [rsp + ARGS + rax]
    test rcx, rcx
    jz   .release_next
    mov  rax, [rcx]
    call [rax + 2*8]                    ; Release()
.release_next:
    inc  rsi
    jmp  .release
.strings:
    mov  rcx, [L(0)]
    call WindowsDeleteString
    mov  rcx, [L(16)]
    call WindowsDeleteString
    mov  eax, r15d
    ENDFUNC

release_slots: db 8, 24, 32, 48, 0      ; startup_sync's interface locals

; wait_async(rcx = IAsyncOperation) -> eax = its status: 1 completed,
; 2 cancelled, 3 failed, 0 still running after 5 seconds
wait_async:
    FUNC 16
    mov  rbx, rcx
    mov  qword [L(0)], 0
    mov  rcx, rbx                       ; its IAsyncInfo
    mov  rax, [rcx]
    lea  rdx, [iidAsyncInfo]
    lea  r8, [L(0)]
    call [rax]                          ; QueryInterface
    xor  esi, esi
    test eax, eax
    jnz  .out
    mov  edi, 500
.poll:
    mov  dword [L(8)], 0
    mov  rcx, [L(0)]
    mov  rax, [rcx]
    lea  rdx, [L(8)]
    call [rax + 7*8]                    ; get_Status
    test eax, eax
    jnz  .release
    mov  esi, [L(8)]
    test esi, esi
    jnz  .release
    mov  ecx, 10
    call Sleep
    dec  edi
    jnz  .poll
.release:
    mov  rcx, [L(0)]
    mov  rax, [rcx]
    call [rax + 2*8]                    ; Release()
.out:
    mov  eax, esi
    ENDFUNC

; run_hidden(rcx = command line) -> eax = its exit code, or -1
run_hidden:
    FUNC 144                            ; STARTUPINFOW, PROCESS_INFORMATION
    mov  rbx, rcx
    lea  rdi, [L(0)]
    xor  eax, eax
    mov  ecx, 144
    rep  stosb
    mov  dword [L(0)], 104
    xor  ecx, ecx
    mov  rdx, rbx
    xor  r8d, r8d
    xor  r9d, r9d
    mov  dword [A5], 0
    mov  dword [A6], 0x08000000         ; CREATE_NO_WINDOW
    mov  qword [A7], 0
    mov  qword [A8], 0
    lea  rax, [L(0)]
    mov  [A9], rax
    lea  rax, [L(104)]
    mov  [A10], rax
    call CreateProcessW
    test eax, eax
    jz   .failed
    mov  rcx, [L(104)]
    mov  edx, 20000
    call WaitForSingleObject
    mov  rcx, [L(104)]
    lea  rdx, [L(128)]
    call GetExitCodeProcess
    mov  rcx, [L(104)]
    call CloseHandle
    mov  rcx, [L(112)]
    call CloseHandle
    mov  eax, [L(128)]
    jmp  .out
.failed:
    mov  eax, -1
.out:
    ENDFUNC
