// =============================================================================
//  Minora for macOS: your day, one tap away.
//
//  Pure ARM64 assembly. No Objective-C or Swift source. AppKit supplies only
//  the window, the mouse and keyboard, and two text boxes; everything you see
//  (sky, fireflies, hills, cards, buttons) is drawn by one custom view with
//  Core Graphics. Selector, class and NSString references are emitted into the
//  Mach-O sections clang uses (__objc_selrefs, __objc_classrefs, __cfstring),
//  so dyld binds them at load time.
//
//  Ways to run:
//    Minora               the window
//    Minora --open N      no window: open moment N and exit. This is what a
//                         schedule runs (via launchd), so nothing stays in
//                         memory between openings.
//    Minora --shot F [edit|toast]
//                         render the window to the PNG file F and exit
//                         (for checking the design without a screen)
//
//  Build:  macos/build.sh   (Xcode command line tools; clang is only the
//                            assembler + linker driver here)
//
//  AAPCS64 / Apple notes:
//    args in x0-x7 (floating point, CGRect/CGPoint/CGSize in d0-d7), result
//    in x0 (or d0/d0-d1). x19-x28, x29, d8-d15 are callee-saved; sp stays
//    16-byte aligned. Variadic arguments (stringWithFormat:) go on the stack.
//    The view is flipped: y grows downwards, (0,0) is the top-left corner.
// =============================================================================

// ---------------------------------------------------------------------------
// Macros
// ---------------------------------------------------------------------------
.macro SEL name, text                       // selector reference
  .section __TEXT,__objc_methname,cstring_literals
LSN_\name: .asciz "\text"
  .section __DATA,__objc_selrefs,literal_pointers,no_dead_strip
  .p2align 3
Lsel_\name: .quad LSN_\name
.endm

.macro CLS name                             // class reference
  .section __DATA,__objc_classrefs,regular,no_dead_strip
  .p2align 3
Lcls_\name: .quad _OBJC_CLASS_$_\name
.endm

.macro NSSTR name, text                     // compile-time NSString (@"...")
  .section __TEXT,__cstring,cstring_literals
LCS_\name: .ascii "\text"
LCE_\name: .byte 0
  .section __DATA,__cfstring
  .p2align 3
\name: .quad ___CFConstantStringClassReference
  .long 0x7c8
  .space 4
  .quad LCS_\name
  .quad LCE_\name - LCS_\name
.endm

.macro SEND name                            // x0 = [x0 name ...]
  adrp x1, Lsel_\name@PAGE
  ldr  x1, [x1, Lsel_\name@PAGEOFF]
  bl   _objc_msgSend
.endm

.macro LDSEL reg, name                      // reg = @selector(name)
  adrp \reg, Lsel_\name@PAGE
  ldr  \reg, [\reg, Lsel_\name@PAGEOFF]
.endm

.macro LDCLS reg, name                      // reg = [Name class]
  adrp \reg, Lcls_\name@PAGE
  ldr  \reg, [\reg, Lcls_\name@PAGEOFF]
.endm

.macro LDEXT reg, sym                       // reg = extern constant (NSString *)
  adrp \reg, \sym@GOTPAGE
  ldr  \reg, [\reg, \sym@GOTPAGEOFF]
  ldr  \reg, [\reg]
.endm

.macro ADR reg, label                       // reg = &label
  adrp \reg, \label@PAGE
  add  \reg, \reg, \label@PAGEOFF
.endm

.macro LDG reg, label                       // reg = global
  adrp \reg, \label@PAGE
  ldr  \reg, [\reg, \label@PAGEOFF]
.endm

.macro STG reg, label, tmp                  // global = reg
  adrp \tmp, \label@PAGE
  str  \reg, [\tmp, \label@PAGEOFF]
.endm

.macro FI dreg, imm                         // dreg = (double) integer
  mov   w9, #\imm
  scvtf \dreg, w9
.endm

.macro FD dreg, label                       // dreg = double constant
  adrp x9, \label@PAGE
  ldr  \dreg, [x9, \label@PAGEOFF]
.endm

.macro OFF dst, base, imm                   // dst = base + integer
  mov   w9, #\imm
  scvtf d31, w9
  fadd  \dst, \base, d31
.endm

.macro RECTI x, y, w, h                     // CGRect in d0-d3
  FI d0, \x
  FI d1, \y
  FI d2, \w
  FI d3, \h
.endm

.macro PROLOGUE                             // save fp, lr, x19-x28
  stp x29, x30, [sp, #-96]!
  mov x29, sp
  stp x19, x20, [sp, #16]
  stp x21, x22, [sp, #32]
  stp x23, x24, [sp, #48]
  stp x25, x26, [sp, #64]
  stp x27, x28, [sp, #80]
.endm

.macro EPILOGUE
  ldp x27, x28, [sp, #80]
  ldp x25, x26, [sp, #64]
  ldp x23, x24, [sp, #48]
  ldp x21, x22, [sp, #32]
  ldp x19, x20, [sp, #16]
  ldp x29, x30, [sp], #96
  ret
.endm

.macro ENTER                                // PROLOGUE + d8-d15
  stp x29, x30, [sp, #-160]!
  mov x29, sp
  stp x19, x20, [sp, #16]
  stp x21, x22, [sp, #32]
  stp x23, x24, [sp, #48]
  stp x25, x26, [sp, #64]
  stp x27, x28, [sp, #80]
  stp d8,  d9,  [sp, #96]
  stp d10, d11, [sp, #112]
  stp d12, d13, [sp, #128]
  stp d14, d15, [sp, #144]
.endm

.macro LEAVE
  ldp d14, d15, [sp, #144]
  ldp d12, d13, [sp, #128]
  ldp d10, d11, [sp, #112]
  ldp d8,  d9,  [sp, #96]
  ldp x27, x28, [sp, #80]
  ldp x25, x26, [sp, #64]
  ldp x23, x24, [sp, #48]
  ldp x21, x22, [sp, #32]
  ldp x19, x20, [sp, #16]
  ldp x29, x30, [sp], #160
  ret
.endm

// browser table entry: title, bundle id, short name, new-window flag,
// private flag, style (0 = flag + all URLs, 1 = Firefox: flag + one URL)
.set NBROWSERS, 8
.set BROWSER_SIZE, 48
.set B_ID, 8
.set B_SHORT, 16
.set B_NEWWIN, 24
.set B_PRIVATE, 32
.set B_STYLE, 40

// "Open it for me": 0 when I tap, 1 at login, 2/3/4 every 15/30/60 min,
// 5 every day at a time
.set WHEN_LOGIN, 1
.set WHEN_DAILY, 5

.set NMOMENTS, 3
.set NSTYLES, 15
.set MAXHITS, 64
.set HIT_SIZE, 48

// header palette layout (see palettes)
.set PAL_SIZE, 224
.set P_HILL1, 96
.set P_HILL2, 128
.set P_ORB, 160
.set P_ORBXY, 192
.set P_STARS, 216

// what a click does (act_table)
.set A_PLAY, 0
.set A_EDIT, 1
.set A_BACK, 2
.set A_BROWSER, 3
.set A_MODE, 4
.set A_WHEN, 5
.set A_TIME, 6
.set A_EVERY, 7
.set A_REMOVE, 8
.set A_ADD, 9
.set A_FEEDBACK, 10

// ---------------------------------------------------------------------------
.text
.globl _main
.p2align 2
_main:
  ENTER
  mov   x19, x0                             // argc
  mov   x20, x1                             // argv
  bl    _objc_autoreleasePoolPush

  cmp   x19, #2
  b.lo  Lm_gui
  ldr   x0, [x20, #8]
  ADR   x1, cs_open_flag
  bl    _strcmp
  cbnz  w0, 1f
  mov   w0, #0                              // "--open [N]": no window
  cmp   x19, #3
  b.lo  _headless
  ldr   x0, [x20, #16]
  bl    _atoi
  b     _headless
1:
  ldr   x0, [x20, #8]                       // "--shot file [edit|toast]"
  ADR   x1, cs_shot_flag
  bl    _strcmp
  cbnz  w0, Lm_gui
  cmp   x19, #3
  b.lo  Lm_gui
  ldr   x9, [x20, #16]
  STG   x9, g_shot_path, x10
  mov   x9, #1
  cmp   x19, #4
  b.lo  2f
  ldr   x10, [x20, #24]
  ldrb  w10, [x10]
  cmp   w10, #'e'
  mov   x11, #2
  csel  x9, x11, x9, eq
  cmp   w10, #'t'
  mov   x11, #3
  csel  x9, x11, x9, eq
2:
  STG   x9, g_shot, x10

Lm_gui:
  LDCLS x0, NSApplication
  SEND  sharedApplication
  mov   x19, x0                             // x19 = NSApp
  mov   x2, #0                              // NSApplicationActivationPolicyRegular
  SEND  setActivationPolicy

  LDEXT x0, _kCGColorSpaceSRGB
  bl    _CGColorSpaceCreateWithName
  STG   x0, g_space, x9
  FD    d0, K_SHADOW_INK
  FD    d1, K_SHADOW_INK+8
  FD    d2, K_SHADOW_INK+16
  FD    d3, K_SHADOW_INK+24
  bl    _CGColorCreateSRGB
  STG   x0, g_shadow_col, x9
  FD    d0, K_SHADOW_ACC
  FD    d1, K_SHADOW_ACC+8
  FD    d2, K_SHADOW_ACC+16
  FD    d3, K_SHADOW_ACC+24
  bl    _CGColorCreateSRGB
  STG   x0, g_shadow_acc, x9

  // --- the view class, built at runtime: draws, clicks, delegate, timers
  LDCLS x0, NSView
  ADR   x1, cs_class_name
  mov   x2, #0
  bl    _objc_allocateClassPair
  mov   x20, x0
  ADR   x21, method_table
  mov   x22, #14
3:
  mov   x0, x20
  ldr   x1, [x21]
  ldr   x1, [x1]                            // selector
  ldr   x2, [x21, #8]                       // implementation
  ldr   x3, [x21, #16]                      // type encoding
  bl    _class_addMethod
  add   x21, x21, #24
  subs  x22, x22, #1
  b.ne  3b
  mov   x0, x20
  bl    _objc_registerClassPair
  mov   x0, x20
  SEND  alloc
  RECTI 0, 0, 640, 520
  SEND  initWithFrame
  mov   x22, x0                             // x22 = the view
  STG   x22, g_view, x9
  mov   x0, x19
  mov   x2, x22
  SEND  setDelegate

  // --- menu bar: app menu (Close, Quit) and Edit menu (Cmd+V/C/X/A/Z)
  LDCLS x0, NSMenu
  SEND  new
  mov   x21, x0
  LDCLS x0, NSMenuItem
  SEND  new
  mov   x23, x0
  mov   x0, x21
  mov   x2, x23
  SEND  addItem
  LDCLS x0, NSMenu
  SEND  new
  mov   x24, x0
  ADR   x2, s_close
  LDSEL x3, performClose
  ADR   x4, s_key_w
  SEND  addItemWithTitle
  mov   x0, x24
  ADR   x2, s_quit
  LDSEL x3, terminate
  ADR   x4, s_key_q
  SEND  addItemWithTitle
  mov   x0, x23
  mov   x2, x24
  SEND  setSubmenu

  LDCLS x0, NSMenuItem
  SEND  new
  mov   x23, x0
  mov   x0, x21
  mov   x2, x23
  SEND  addItem
  LDCLS x0, NSMenu
  SEND  alloc
  ADR   x2, s_edit
  SEND  initWithTitle
  mov   x24, x0
  ADR   x25, edit_items
  mov   x26, #6
4:
  mov   x0, x24
  ldr   x2, [x25]
  ldr   x3, [x25, #8]
  ldr   x3, [x3]
  ldr   x4, [x25, #16]
  SEND  addItemWithTitle
  add   x25, x25, #24
  subs  x26, x26, #1
  b.ne  4b
  mov   x0, x23
  mov   x2, x24
  SEND  setSubmenu
  mov   x0, x19
  mov   x2, x21
  SEND  setMainMenu

  // --- the window: the view fills it, under a see-through title bar
  LDCLS x0, NSWindow
  SEND  alloc
  RECTI 0, 0, 640, 520
  mov   x2, #0x8007                         // titled|closable|mini|fullSizeContent
  mov   x3, #2                              // NSBackingStoreBuffered
  mov   x4, #0
  SEND  initWithContentRect
  mov   x21, x0
  STG   x21, g_win, x9
  ADR   x2, s_brand
  SEND  setTitle
  mov   x0, x21
  mov   x2, #1
  SEND  setTitlebarAppearsTransparent
  mov   x0, x21
  mov   x2, #1                              // NSWindowTitleHidden
  SEND  setTitleVisibility
  mov   x0, x21
  mov   x2, #0
  SEND  setReleasedWhenClosed
  LDCLS x0, NSColorSpace                    // sRGB only: an 8-bit surface,
  SEND  sRGBColorSpace                      // half the memory of the deep one
  mov   x2, x0
  mov   x0, x21
  SEND  setColorSpace
  LDCLS x0, NSAppearance                    // our colours are light ones
  LDEXT x2, _NSAppearanceNameAqua
  SEND  appearanceNamed
  mov   x2, x0
  mov   x0, x21
  SEND  setAppearance
  mov   x0, x21
  mov   x2, x22
  SEND  setContentView
  mov   x0, x21
  SEND  center

  // --- styles, clock titles, browsers, saved moments
  bl    _build_styles
  bl    _scan_browsers
  bl    _load_state
  bl    _cleanup_old

  LDG   x9, g_shot
  cbz   x9, 6f
  cmp   x9, #2
  b.ne  5f
  mov   x0, #0
  bl    _act_edit
5:
  LDG   x9, g_shot
  cmp   x9, #3
  b.ne  7f
  LDG   x9, g_browser                       // the demo message names the chosen browser
  cmp   x9, #NBROWSERS
  csel  x9, x9, xzr, lo
  ADR   x10, browsers
  mov   x11, #BROWSER_SIZE
  madd  x9, x9, x11, x10
  ldr   x2, [x9, #B_SHORT]
  ADR   x0, s_fmt_tabsN
  mov   x1, #3
  bl    _format2
  mov   w1, #0
  bl    _toast
7:
  LDG   x0, g_shot_path
  bl    _snapshot                           // does not return

6:
  mov   x0, x21
  mov   x2, #0
  SEND  makeKeyAndOrderFront
  mov   x0, x21
  mov   x2, x22
  SEND  makeFirstResponder
  mov   x0, x19
  mov   x2, #1
  SEND  activateIgnoringOtherApps
  mov   x0, x22                             // once settled, give unused
  LDSEL x2, relieve                         // memory back to the system
  mov   x3, #0
  FD    d0, K_RELIEF_SECS
  SEND  performSelector
  mov   x0, x19
  SEND  run                                 // returns only at exit
  mov   w0, #0
  LEAVE

// ---------------------------------------------------------------------------
// _headless(w0 = moment): open one moment's websites and exit once the system
// has handed them to the browser. No NSApplication, no window.
// ---------------------------------------------------------------------------
.p2align 2
_headless:
  sxtw  x21, w0
  mov   w0, #20                             // safety net: never linger
  bl    _alarm
  LDCLS x0, NSUserDefaults
  SEND  standardUserDefaults
  mov   x19, x0
  ADR   x2, s_key_moments
  SEND  arrayForKey
  cbz   x0, 9f
  mov   x20, x0
  SEND  count
  cmp   x21, x0
  b.hs  9f
  mov   x0, x20
  mov   x2, x21
  SEND  objectAtIndex
  ADR   x2, s_key_urls
  SEND  objectForKey
  cbz   x0, 9f
  mov   x20, x0
  mov   x0, x19
  ADR   x2, s_key_browser
  SEND  integerForKey
  mov   x21, x0
  mov   x0, x19
  ADR   x2, s_key_mode
  SEND  integerForKey
  mov   x2, x0
  mov   x1, x21
  mov   x0, x20
  bl    _open_list
  mov   x9, #1
  ADR   x10, g_done
  stlr  x9, [x10]
  ADR   x10, g_pending
  ldar  x9, [x10]
  cbz   x9, 9f
  bl    _dispatch_main                      // wait for the completion handler
9:
  mov   w0, #0
  bl    __exit

// completion handler (a global block): when the last launch has been handed
// over and a headless run has finished issuing them, exit
.p2align 2
_launch_done:
  ADR   x9, g_pending
  mov   x10, #-1
  ldaddal x10, x11, [x9]
  cmp   x11, #1
  b.ne  1f
  ADR   x9, g_done
  ldar  x10, [x9]
  cbz   x10, 1f
  mov   w0, #0
  b     __exit
1:
  ret

// ---------------------------------------------------------------------------
// _open_list(x0 = websites, one per line, x1 = browser index,
//            x2 = mode 0 tabs / 1 window / 2 private)
//   -> x0 = status NSString, w1 = 1 if it's an error
//   trim lines, skip blanks and # notes, add https:// where there's no
//   scheme, then hand the URLs to the browser in one go (tabs of one window)
// ---------------------------------------------------------------------------
.p2align 2
_open_list:
  PROLOGUE
  mov   x27, x1
  cmp   x2, #3
  csel  x28, x2, xzr, lo
  bl    _sites
  mov   x19, x0                             // x19 = lines
  LDCLS x0, NSCharacterSet
  SEND  alphanumericCharacterSet
  SEND  invertedSet
  mov   x25, x0                             // x25 = not a scheme character
  LDCLS x0, NSMutableArray
  SEND  array
  mov   x21, x0                             // x21 = URLs
  mov   x0, x19
  SEND  count
  mov   x22, x0
  mov   x23, #0
  mov   x26, #0x7fffffffffffffff            // NSNotFound
Lol_line:
  cmp   x23, x22
  b.hs  Lol_parsed
  mov   x0, x19
  mov   x2, x23
  SEND  objectAtIndex
  mov   x24, x0
  ADR   x2, s_scheme_sep                    // scheme = letters/digits then "://"
  SEND  rangeOfString
  cmp   x0, x26
  b.eq  Lol_prefix
  cbz   x0, Lol_prefix
  mov   x2, x0
  mov   x0, x24
  SEND  substringToIndex
  mov   x2, x25
  SEND  rangeOfCharacterFromSet
  cmp   x0, x26
  b.eq  Lol_url
Lol_prefix:
  ADR   x0, s_https
  mov   x2, x24
  SEND  stringByAppendingString
  mov   x24, x0
Lol_url:
  LDCLS x0, NSURL
  mov   x2, x24
  SEND  URLWithString
  cbz   x0, Lol_next
  mov   x2, x0
  mov   x0, x21
  SEND  addObject
Lol_next:
  add   x23, x23, #1
  b     Lol_line

Lol_parsed:
  mov   x0, x21
  SEND  count
  mov   x22, x0                             // x22 = how many
  cbnz  x22, 1f
  ADR   x0, s_st_nothing
  mov   w1, #1
  b     Lol_ret

1:                                          // x27 = browser table entry
  cmp   x27, #NBROWSERS
  csel  x27, x27, xzr, lo
  mov   x9, #BROWSER_SIZE
  ADR   x10, browsers
  madd  x27, x27, x9, x10
  LDCLS x0, NSWorkspace
  SEND  sharedWorkspace
  mov   x19, x0                             // x19 = workspace
  ldr   x2, [x27, #B_ID]
  cbnz  x2, Lol_named

  // default browser: find it, and if we know it, use its options too
  LDCLS x0, NSURL
  ADR   x2, s_probe_url
  SEND  URLWithString
  mov   x2, x0
  mov   x0, x19
  SEND  URLForApplicationToOpenURL
  mov   x20, x0
  cbz   x20, Lol_missing
  LDCLS x0, NSBundle
  mov   x2, x20
  SEND  bundleWithURL
  SEND  bundleIdentifier
  mov   x23, x0
  cbz   x23, Lol_have_app
  ADR   x24, browsers
  add   x24, x24, #BROWSER_SIZE
  mov   x25, #(NBROWSERS - 1)
2:
  mov   x0, x23
  ldr   x2, [x24, #B_ID]
  SEND  isEqualToString
  tst   w0, #0xff
  b.ne  3f
  add   x24, x24, #BROWSER_SIZE
  subs  x25, x25, #1
  b.ne  2b
  b     Lol_have_app
3:
  mov   x27, x24
  b     Lol_have_app

Lol_named:
  mov   x0, x19
  SEND  URLForApplicationWithBundleIdentifier
  mov   x20, x0                             // x20 = the browser app
  cbz   x20, Lol_missing

Lol_have_app:
  mov   x24, #0                             // x24 = window/private flag
  mov   x25, #0                             // x25 = 1 if we fell back to tabs
  cbz   x28, Lol_tabs
  cmp   x28, #1
  ldr   x9, [x27, #B_NEWWIN]
  ldr   x10, [x27, #B_PRIVATE]
  csel  x24, x9, x10, eq
  cbnz  x24, Lol_flagged
  mov   x25, #1

Lol_tabs:                                   // plain tabs: one Apple Event
  LDCLS x0, NSWorkspaceOpenConfiguration
  SEND  configuration
  mov   x23, x0
  bl    _pending_inc
  mov   x0, x19
  mov   x2, x21
  mov   x3, x20
  mov   x4, x23
  ADR   x5, launch_block
  SEND  openURLs
  b     Lol_status

Lol_flagged:                                // new / private window: arguments
  mov   x0, x21
  ADR   x2, s_absoluteString
  SEND  valueForKey                         // URL strings
  mov   x26, x0
  ldr   x9, [x27, #B_STYLE]
  cbnz  x9, Lol_firefox
  LDCLS x0, NSMutableArray                  // flag url1 url2 ...
  SEND  array
  mov   x23, x0
  mov   x2, x24
  SEND  addObject
  mov   x0, x23
  mov   x2, x26
  SEND  addObjectsFromArray
  mov   x0, x19
  mov   x1, x20
  mov   x2, x23
  bl    _launch_args
  b     Lol_status

Lol_firefox:                                // Firefox takes one URL per flag
  mov   x23, #0
4:
  LDCLS x0, NSMutableArray
  SEND  array
  mov   x21, x0
  mov   x2, x24
  SEND  addObject
  mov   x0, x26
  mov   x2, x23
  SEND  objectAtIndex
  mov   x2, x0
  mov   x0, x21
  SEND  addObject
  mov   x0, x19
  mov   x1, x20
  mov   x2, x21
  bl    _launch_args
  add   x23, x23, #1
  cmp   x23, x22
  b.hs  Lol_status
  movz  w0, #0x0f, lsl #16                  // ~1 s: let it start up
  bl    _usleep
  cmp   x28, #2
  b.eq  4b                                  // private: each URL the same way
  mov   x0, x26                             // new window: the rest as its tabs
  mov   x2, x23
  sub   x3, x22, x23
  SEND  subarrayWithRange
  mov   x2, x0
  LDCLS x0, NSMutableArray
  SEND  arrayWithArray
  mov   x2, x0
  mov   x0, x19
  mov   x1, x20
  bl    _launch_args

Lol_status:
  ldr   x2, [x27, #B_SHORT]
  ADR   x0, s_fmt_fallback
  cbnz  x25, 5f
  cmp   x22, #1
  cset  x9, ne
  add   x9, x9, x28, lsl #1
  ADR   x10, opened_formats
  ldr   x0, [x10, x9, lsl #3]
5:
  mov   x1, x22
  bl    _format2
  mov   w1, #0
  b     Lol_ret

Lol_missing:
  ADR   x0, s_fmt_missing
  ldr   x1, [x27, #B_SHORT]
  bl    _format2
  mov   w1, #1
Lol_ret:
  EPILOGUE

// _launch_args(x0 = workspace, x1 = app URL, x2 = argument array)
.p2align 2
_launch_args:
  PROLOGUE
  mov   x19, x0
  mov   x20, x1
  mov   x21, x2
  LDCLS x0, NSWorkspaceOpenConfiguration
  SEND  configuration
  mov   x22, x0
  mov   x2, x21
  SEND  setArguments
  mov   x0, x22                             // a fresh process hands the command
  mov   x2, #1                              // line to the running browser
  SEND  setCreatesNewApplicationInstance
  bl    _pending_inc
  mov   x0, x19
  mov   x2, x20
  mov   x3, x22
  ADR   x4, launch_block
  SEND  openApplicationAtURL
  EPILOGUE

.p2align 2
_pending_inc:
  ADR   x9, g_pending
  mov   x10, #1
  ldaddal x10, x11, [x9]
  ret

// ---------------------------------------------------------------------------
// _apply_schedule(x0 = when, x1 = minutes after midnight, x2 = moment,
//                 x3 = moment name) -> x0 = status NSString, w1 = 1 if error
//   One LaunchAgent per moment runs "Minora --open N" at login, every N
//   minutes, or every day at a time.
// ---------------------------------------------------------------------------
.p2align 2
_apply_schedule:
  ENTER
  mov   x19, x0
  mov   x20, x1
  mov   x26, x2
  mov   x27, x3
  ADR   x0, s_fmt_label
  mov   x1, x26
  bl    _format2
  mov   x28, x0                             // x28 = label
  bl    _NSHomeDirectory
  mov   x1, x0
  ADR   x0, s_fmt_agent_path
  mov   x2, x28
  bl    _format2
  mov   x21, x0                             // x21 = plist path

  bl    _getuid                             // stop the current schedule
  mov   x1, x0
  ADR   x0, s_fmt_gui_label
  mov   x2, x28
  bl    _format2
  SEND  UTF8String
  mov   x1, x0
  ADR   x0, cs_bootout
  mov   x2, #0
  bl    _launchctl

  cbnz  x19, 1f
  LDCLS x0, NSFileManager                   // "When I tap play": remove it
  SEND  defaultManager
  mov   x2, x21
  mov   x3, #0
  SEND  removeItemAtPath
  ADR   x0, s_fmt_sched_off
  mov   x1, x27
  bl    _format2
  mov   w1, #0
  b     Las_ret

1:
  LDCLS x0, NSFileManager
  SEND  defaultManager
  mov   x22, x0
  mov   x0, x21
  SEND  stringByDeletingLastPathComponent
  mov   x2, x0
  mov   x0, x22
  mov   x3, #1
  mov   x4, #0
  mov   x5, #0
  SEND  createDirectoryAtPath

  LDCLS x0, NSMutableDictionary
  SEND  dictionary
  mov   x22, x0                             // x22 = the job
  mov   x2, x28
  ADR   x3, s_key_Label
  SEND  setObject
  LDCLS x0, NSMutableArray
  SEND  array
  mov   x23, x0
  LDCLS x0, NSBundle
  SEND  mainBundle
  SEND  executablePath
  mov   x2, x0
  mov   x0, x23
  SEND  addObject
  mov   x0, x23
  ADR   x2, s_open_flag
  SEND  addObject
  ADR   x0, s_fmt_ld
  mov   x1, x26
  bl    _format2
  mov   x2, x0
  mov   x0, x23
  SEND  addObject
  mov   x0, x22
  mov   x2, x23
  ADR   x3, s_key_ProgramArguments
  SEND  setObject
  LDCLS x0, NSDictionary                    // small-object allocator off:
  ADR   x2, s_zero                          // a smaller peak for each run
  ADR   x3, s_key_MallocNanoZone
  SEND  dictionaryWithObject
  mov   x2, x0
  mov   x0, x22
  ADR   x3, s_key_EnvironmentVariables
  SEND  setObject

  cmp   x19, #WHEN_LOGIN
  b.ne  2f
  LDCLS x0, NSNumber
  mov   x2, #1
  SEND  numberWithBool
  mov   x2, x0
  mov   x0, x22
  ADR   x3, s_key_RunAtLoad
  SEND  setObject
  ADR   x0, s_fmt_sched_login
  mov   x1, x27
  bl    _format2
  mov   x24, x0
  b     4f
2:
  cmp   x19, #WHEN_DAILY
  b.eq  3f
  ADR   x9, interval_seconds                // every 15 / 30 / 60 minutes
  sub   x10, x19, #2
  ldr   x2, [x9, x10, lsl #3]
  LDCLS x0, NSNumber
  SEND  numberWithInteger
  mov   x2, x0
  mov   x0, x22
  ADR   x3, s_key_StartInterval
  SEND  setObject
  ADR   x9, sched_formats
  sub   x10, x19, #2
  ldr   x0, [x9, x10, lsl #3]
  mov   x1, x27
  bl    _format2
  mov   x24, x0
  b     4f
3:
  LDCLS x0, NSMutableDictionary             // every day at HH:MM
  SEND  dictionary
  mov   x23, x0
  mov   x9, #60
  udiv  x2, x20, x9
  LDCLS x0, NSNumber
  SEND  numberWithInteger
  mov   x2, x0
  mov   x0, x23
  ADR   x3, s_key_Hour
  SEND  setObject
  mov   x9, #60
  udiv  x10, x20, x9
  msub  x2, x10, x9, x20
  LDCLS x0, NSNumber
  SEND  numberWithInteger
  mov   x2, x0
  mov   x0, x23
  ADR   x3, s_key_Minute
  SEND  setObject
  mov   x0, x22
  mov   x2, x23
  ADR   x3, s_key_StartCalendarInterval
  SEND  setObject
  mov   x0, x20
  bl    _time_title
  mov   x2, x0
  mov   x1, x27
  ADR   x0, s_fmt_sched_daily
  bl    _format2
  mov   x24, x0
4:
  mov   x0, x22
  mov   x2, x21
  mov   x3, #1
  SEND  writeToFile
  tst   w0, #0xff
  b.eq  Las_fail
  cmp   x19, #WHEN_LOGIN                    // login: takes effect next login
  b.eq  5f                                  // (loading it now would open now)
  bl    _getuid
  mov   x1, x0
  ADR   x0, s_fmt_gui
  bl    _format2
  SEND  UTF8String
  mov   x23, x0
  mov   x0, x21
  SEND  UTF8String
  mov   x2, x0
  mov   x1, x23
  ADR   x0, cs_bootstrap
  bl    _launchctl
  cbnz  w0, Las_fail
5:
  mov   x0, x24
  mov   w1, #0
  b     Las_ret
Las_fail:
  ADR   x0, s_st_sched_fail
  mov   w1, #1
Las_ret:
  LEAVE

// _launchctl(x0 = subcommand, x1 = arg, x2 = arg or 0) -> w0 = exit status
.p2align 2
_launchctl:
  stp   x29, x30, [sp, #-64]!
  mov   x29, sp
  ADR   x9, cs_launchctl_name
  stp   x9, x0, [sp, #16]                   // argv
  stp   x1, x2, [sp, #32]
  str   xzr, [sp, #48]
  add   x0, sp, #56                         // &pid
  ADR   x1, cs_launchctl_path
  mov   x2, #0
  mov   x3, #0
  add   x4, sp, #16
  mov   x5, #0
  bl    _posix_spawn
  cbnz  w0, 1f
  ldr   w0, [sp, #56]
  add   x1, sp, #60                         // &status
  mov   w2, #0
  bl    _waitpid
  ldr   w0, [sp, #60]
  b     2f
1:
  mov   w0, #-1
2:
  ldp   x29, x30, [sp], #64
  ret

// _cleanup_old: the earlier "Open Multiple Tabs" schedule, if any, is retired
.p2align 2
_cleanup_old:
  ENTER
  bl    _NSHomeDirectory
  ADR   x2, s_old_agent_path
  SEND  stringByAppendingPathComponent
  mov   x19, x0
  LDCLS x0, NSFileManager
  SEND  defaultManager
  mov   x20, x0
  mov   x2, x19
  SEND  fileExistsAtPath
  tst   w0, #0xff
  b.eq  1f
  bl    _getuid
  mov   x1, x0
  ADR   x0, s_fmt_old_label
  bl    _format2
  SEND  UTF8String
  mov   x1, x0
  ADR   x0, cs_bootout
  mov   x2, #0
  bl    _launchctl
  mov   x0, x20
  mov   x2, x19
  mov   x3, #0
  SEND  removeItemAtPath
1:
  LEAVE

// ---------------------------------------------------------------------------
// Moments: an array of 3 dictionaries { name, urls, when, time }
// ---------------------------------------------------------------------------

// _mget(x0 = moment, x1 = key) -> x0 = value
.p2align 2
_mget:
  stp   x29, x30, [sp, #-32]!
  mov   x29, sp
  str   x19, [sp, #16]
  mov   x19, x1
  mov   x2, x0
  LDG   x0, g_moments
  SEND  objectAtIndex
  mov   x2, x19
  SEND  objectForKey
  ldr   x19, [sp, #16]
  ldp   x29, x30, [sp], #32
  ret

// _mint(x0 = moment, x1 = key) -> x0 = integer value
.p2align 2
_mint:
  stp   x29, x30, [sp, #-16]!
  mov   x29, sp
  bl    _mget
  SEND  integerValue
  ldp   x29, x30, [sp], #16
  ret

// _mset(x0 = moment, x1 = key, x2 = value)
.p2align 2
_mset:
  stp   x29, x30, [sp, #-32]!
  mov   x29, sp
  stp   x19, x20, [sp, #16]
  mov   x19, x1
  mov   x20, x2
  mov   x2, x0
  LDG   x0, g_moments
  SEND  objectAtIndex
  mov   x2, x20
  mov   x3, x19
  SEND  setObject
  ldp   x19, x20, [sp, #16]
  ldp   x29, x30, [sp], #32
  ret

// _mseti(x0 = moment, x1 = key, x2 = integer)
.p2align 2
_mseti:
  stp   x29, x30, [sp, #-32]!
  mov   x29, sp
  stp   x19, x20, [sp, #16]
  mov   x19, x0
  mov   x20, x1
  LDCLS x0, NSNumber
  SEND  numberWithInteger
  mov   x2, x0
  mov   x0, x19
  mov   x1, x20
  bl    _mset
  ldp   x19, x20, [sp, #16]
  ldp   x29, x30, [sp], #32
  ret

// _sites(x0 = text) -> NSMutableArray of trimmed lines, no blanks or # notes
.p2align 2
_sites:
  PROLOGUE
  mov   x19, x0
  LDCLS x0, NSMutableArray
  SEND  array
  mov   x20, x0
  cbz   x19, 9f
  LDCLS x0, NSCharacterSet
  SEND  newlineCharacterSet
  mov   x2, x0
  mov   x0, x19
  SEND  componentsSeparatedByCharactersInSet
  mov   x21, x0
  LDCLS x0, NSCharacterSet
  SEND  whitespaceCharacterSet
  mov   x22, x0
  mov   x0, x21
  SEND  count
  mov   x23, x0
  mov   x24, #0
1:
  cmp   x24, x23
  b.hs  9f
  mov   x0, x21
  mov   x2, x24
  SEND  objectAtIndex
  mov   x2, x22
  SEND  stringByTrimmingCharactersInSet
  mov   x25, x0
  SEND  length
  cbz   x0, 2f
  mov   x0, x25
  ADR   x2, s_hash
  SEND  hasPrefix
  tst   w0, #0xff                           // BOOL: only the low byte counts
  b.ne  2f
  mov   x0, x20
  mov   x2, x25
  SEND  addObject
2:
  add   x24, x24, #1
  b     1b
9:
  mov   x0, x20
  EPILOGUE

// _host(x0 = website as typed) -> the part people recognise: news.com
.p2align 2
_host:
  PROLOGUE
  mov   x19, x0
  ADR   x2, s_scheme_sep
  SEND  rangeOfString
  mov   x9, #0x7fffffffffffffff
  cmp   x0, x9
  b.eq  1f
  add   x2, x0, #3
  mov   x0, x19
  SEND  substringFromIndex
  mov   x19, x0
1:
  mov   x0, x19
  ADR   x2, s_www
  SEND  hasPrefix
  tst   w0, #0xff
  b.eq  2f
  mov   x0, x19
  mov   x2, #4
  SEND  substringFromIndex
  mov   x19, x0
2:
  mov   x0, x19
  ADR   x2, s_slash
  SEND  rangeOfString
  mov   x9, #0x7fffffffffffffff
  cmp   x0, x9
  b.eq  3f
  cbz   x0, 3f
  mov   x2, x0
  mov   x0, x19
  SEND  substringToIndex
  mov   x19, x0
3:
  mov   x0, x19
  EPILOGUE

// _time_title(x0 = minutes after midnight) -> "9:00 AM" in the user's format
// (the titles are made the first time one is needed: date formatting
// loads a lot of locale data, and many people never use a daily time)
.p2align 2
_time_title:
  stp   x29, x30, [sp, #-32]!
  mov   x29, sp
  str   x19, [sp, #16]
  mov   x9, #30
  udiv  x19, x0, x9
  cmp   x19, #48
  csel  x19, x19, xzr, lo
  LDG   x9, g_time_titles
  cbnz  x9, 1f
  bl    _build_time_titles
1:
  ADR   x9, g_time_titles
  ldr   x0, [x9, x19, lsl #3]
  ldr   x19, [sp, #16]
  ldp   x29, x30, [sp], #32
  ret

// _when_label(x0 = moment) -> short text for the card: "Daily, 8:00 AM"
.p2align 2
_when_label:
  PROLOGUE
  mov   x19, x0
  ADR   x1, s_key_when
  bl    _mint
  cmp   x0, #WHEN_DAILY
  b.eq  1f
  csel  x0, x0, xzr, lo
  ADR   x9, when_short
  ldr   x0, [x9, x0, lsl #3]
  b     9f
1:
  mov   x0, x19
  ADR   x1, s_key_time
  bl    _mint
  bl    _time_title
  mov   x1, x0
  ADR   x0, s_fmt_daily_short
  bl    _format2
9:
  EPILOGUE

// _load_state: moments, browser and mode from NSUserDefaults (or a first-run
// set of three moments)
.p2align 2
_load_state:
  PROLOGUE
  LDCLS x0, NSUserDefaults
  SEND  standardUserDefaults
  mov   x19, x0
  LDCLS x0, NSMutableArray
  SEND  new
  mov   x20, x0
  STG   x20, g_moments, x9
  mov   x0, x19
  ADR   x2, s_key_moments
  SEND  arrayForKey
  mov   x21, x0
  cbz   x21, Lls_first
  SEND  count
  cmp   x0, #NMOMENTS
  b.ne  Lls_first
  mov   x22, #0
1:
  mov   x0, x21
  mov   x2, x22
  SEND  objectAtIndex
  SEND  mutableCopy
  mov   x2, x0
  mov   x0, x20
  SEND  addObject
  add   x22, x22, #1
  cmp   x22, #NMOMENTS
  b.lo  1b
  b     Lls_settings

Lls_first:
  ADR   x21, first_moments                  // name, websites, time
  mov   x22, #NMOMENTS
2:
  LDCLS x0, NSMutableDictionary
  SEND  dictionary
  mov   x23, x0
  ldr   x2, [x21]
  ADR   x3, s_key_name
  SEND  setObject
  mov   x0, x23
  ldr   x2, [x21, #8]
  ADR   x3, s_key_urls
  SEND  setObject
  LDCLS x0, NSNumber
  mov   x2, #0
  SEND  numberWithInteger
  mov   x2, x0
  mov   x0, x23
  ADR   x3, s_key_when
  SEND  setObject
  LDCLS x0, NSNumber
  ldr   x2, [x21, #16]
  SEND  numberWithInteger
  mov   x2, x0
  mov   x0, x23
  ADR   x3, s_key_time
  SEND  setObject
  mov   x0, x20
  mov   x2, x23
  SEND  addObject
  add   x21, x21, #24
  subs  x22, x22, #1
  b.ne  2b

Lls_settings:
  mov   x0, x19                             // browser: saved, else the default
  ADR   x2, s_key_browser
  SEND  objectForKey
  LDG   x22, g_default_idx
  cbz   x0, 3f
  SEND  integerValue
  cmp   x0, #NBROWSERS
  b.hs  3f
  ADR   x9, g_icons                         // still installed?
  ldr   x9, [x9, x0, lsl #3]
  cbz   x9, 3f
  mov   x22, x0
3:
  STG   x22, g_browser, x9
  mov   x0, x19
  ADR   x2, s_key_mode
  SEND  integerForKey
  cmp   x0, #3
  csel  x0, x0, xzr, lo
  STG   x0, g_mode, x9
  EPILOGUE

// _save: moments and settings to NSUserDefaults
.p2align 2
_save:
  PROLOGUE
  LDCLS x0, NSUserDefaults
  SEND  standardUserDefaults
  mov   x19, x0
  LDG   x2, g_moments
  ADR   x3, s_key_moments
  SEND  setObject
  mov   x0, x19
  LDG   x2, g_browser
  ADR   x3, s_key_browser
  SEND  setInteger
  mov   x0, x19
  LDG   x2, g_mode
  ADR   x3, s_key_mode
  SEND  setInteger
  EPILOGUE

// _scan_browsers: icons of the browsers on this Mac, and which is the default
.p2align 2
_scan_browsers:
  PROLOGUE
  LDCLS x0, NSWorkspace
  SEND  sharedWorkspace
  mov   x19, x0
  mov   x20, #1
1:
  ADR   x9, browsers
  mov   x10, #BROWSER_SIZE
  madd  x9, x20, x10, x9
  ldr   x2, [x9, #B_ID]
  mov   x0, x19
  SEND  URLForApplicationWithBundleIdentifier
  cbz   x0, 2f
  SEND  path
  mov   x2, x0
  mov   x0, x19
  SEND  iconForFile
  ADR   x9, g_icons
  str   x0, [x9, x20, lsl #3]
2:
  add   x20, x20, #1
  cmp   x20, #NBROWSERS
  b.lo  1b

  LDCLS x0, NSURL                           // the default browser
  ADR   x2, s_probe_url
  SEND  URLWithString
  mov   x2, x0
  mov   x0, x19
  SEND  URLForApplicationToOpenURL
  mov   x21, x0
  cbz   x21, 9f
  LDCLS x0, NSBundle
  mov   x2, x21
  SEND  bundleWithURL
  SEND  bundleIdentifier
  mov   x22, x0
  cbz   x22, 5f
  mov   x20, #1
3:
  ADR   x9, browsers
  mov   x10, #BROWSER_SIZE
  madd  x9, x20, x10, x9
  ldr   x2, [x9, #B_ID]
  mov   x0, x22
  SEND  isEqualToString
  tst   w0, #0xff
  b.ne  4f
  add   x20, x20, #1
  cmp   x20, #NBROWSERS
  b.lo  3b
  b     5f
4:
  STG   x20, g_default_idx, x9
  b     9f
5:                                          // a browser we don't list: show it
  mov   x0, x21                             // as entry 0, "your default browser"
  SEND  path
  mov   x2, x0
  mov   x0, x19
  SEND  iconForFile
  STG   x0, g_icons, x9
9:
  EPILOGUE

// _build_styles: the text styles (rounded system font + colour)
.p2align 2
_build_styles:
  ENTER
  ADR   x19, style_defs
  mov   x20, #0
1:
  ldp   d0, d1, [x19]
  bl    _font
  mov   x21, x0
  ldr   x9, [x19, #16]
  ldp   d0, d1, [x9]
  ldp   d2, d3, [x9, #16]
  LDCLS x0, NSColor
  SEND  colorWithSRGBRed
  mov   x22, x0
  sub   sp, sp, #32
  LDEXT x9, _NSFontAttributeName
  LDEXT x10, _NSForegroundColorAttributeName
  stp   x9, x10, [sp]                       // keys
  stp   x21, x22, [sp, #16]                 // values
  LDCLS x0, NSDictionary
  add   x2, sp, #16
  mov   x3, sp
  mov   x4, #2
  SEND  dictionaryWithObjects
  add   sp, sp, #32
  ADR   x9, g_styles
  str   x0, [x9, x20, lsl #3]
  add   x19, x19, #24
  add   x20, x20, #1
  cmp   x20, #NSTYLES
  b.lo  1b
  LEAVE

// _font(d0 = size, d1 = weight) -> the rounded system font
.p2align 2
_font:
  ENTER
  fmov  d8, d0
  LDCLS x0, NSFont
  SEND  systemFontOfSize_weight
  mov   x19, x0
  SEND  fontDescriptor
  LDEXT x2, _NSFontDescriptorSystemDesignRounded
  SEND  fontDescriptorWithDesign
  cbz   x0, 1f
  mov   x2, x0
  LDCLS x0, NSFont
  fmov  d0, d8
  SEND  fontWithDescriptor_size
  cbz   x0, 1f
  mov   x19, x0
1:
  mov   x0, x19
  LEAVE

// _build_time_titles: 48 half-hour times, in the user's clock format
.p2align 2
_build_time_titles:
  PROLOGUE
  LDCLS x0, NSCalendar
  SEND  currentCalendar
  mov   x19, x0
  ADR   x20, g_time_titles
  mov   x21, #0
1:
  LDCLS x0, NSDate
  SEND  date
  mov   x5, x0
  mov   x0, x19
  lsr   x2, x21, #1                         // hour
  and   x3, x21, #1
  mov   x9, #30
  mul   x3, x3, x9                          // minute
  mov   x4, #0
  mov   x6, #0
  SEND  dateBySettingHour
  mov   x2, x0
  LDCLS x0, NSDateFormatter
  mov   x3, #0                              // no date
  mov   x4, #1                              // short time
  SEND  localizedStringFromDate
  SEND  retain                              // kept for the app's lifetime
  str   x0, [x20, x21, lsl #3]
  add   x21, x21, #1
  cmp   x21, #48
  b.lo  1b
  EPILOGUE

// _hour -> x0 = the hour now (MINORA_HOUR overrides it, for the design shots)
.p2align 2
_hour:
  stp   x29, x30, [sp, #-32]!
  mov   x29, sp
  str   x19, [sp, #16]
  ADR   x0, cs_hour_env
  bl    _getenv
  cbz   x0, 1f
  bl    _atoi
  b     2f
1:
  LDCLS x0, NSCalendar
  SEND  currentCalendar
  mov   x19, x0
  LDCLS x0, NSDate
  SEND  date
  mov   x3, x0
  mov   x0, x19
  mov   x2, #32                             // NSCalendarUnitHour
  SEND  component
2:
  ldr   x19, [sp, #16]
  ldp   x29, x30, [sp], #32
  ret

// _format2(x0 = format, x1, x2 = arguments) -> [NSString stringWithFormat:]
// (variadic, so the two arguments travel on the stack)
.p2align 2
_format2:
  sub   sp, sp, #32
  stp   x29, x30, [sp, #16]
  add   x29, sp, #16
  stp   x1, x2, [sp]
  mov   x2, x0
  LDCLS x0, NSString
  SEND  stringWithFormat
  ldp   x29, x30, [sp, #16]
  add   sp, sp, #32
  ret

// _snapshot(x0 = PNG path, a C string): render the view and exit
.p2align 2
_snapshot:
  ENTER
  mov   x19, x0
  LDG   x20, g_view
  mov   x0, x20
  SEND  bounds
  fmov  d8, d0
  fmov  d9, d1
  fmov  d10, d2
  fmov  d11, d3
  mov   x0, x20
  SEND  bitmapImageRepForCachingDisplayInRect
  mov   x21, x0
  mov   x0, x20
  fmov  d0, d8
  fmov  d1, d9
  fmov  d2, d10
  fmov  d3, d11
  mov   x2, x21
  SEND  cacheDisplayInRect
  LDCLS x0, NSDictionary
  SEND  dictionary
  mov   x3, x0
  mov   x0, x21
  mov   x2, #4                              // NSBitmapImageFileTypePNG
  SEND  representationUsingType
  mov   x22, x0
  LDCLS x0, NSString
  mov   x2, x19
  SEND  stringWithUTF8String
  mov   x2, x0
  mov   x0, x22
  mov   x3, #1
  SEND  writeToFile
  mov   w0, #0
  bl    _exit

// ---------------------------------------------------------------------------
// Drawing primitives. g_cg is the current CGContext (set in drawRect:).
// Rectangles travel in d0-d3 (x, y, width, height).
// ---------------------------------------------------------------------------

// _setfill / _setstroke(x0 = colour: 4 doubles r, g, b, a)
.p2align 2
_setfill:
  ldp   d0, d1, [x0]
  ldp   d2, d3, [x0, #16]
  LDG   x0, g_cg
  b     _CGContextSetRGBFillColor

.p2align 2
_setstroke:
  ldp   d0, d1, [x0]
  ldp   d2, d3, [x0, #16]
  LDG   x0, g_cg
  b     _CGContextSetRGBStrokeColor

.p2align 2
_fillrect:
  LDG   x0, g_cg
  b     _CGContextFillRect

.p2align 2
_filloval:
  LDG   x0, g_cg
  b     _CGContextFillEllipseInRect

.p2align 2
_gsave:
  LDG   x0, g_cg
  b     _CGContextSaveGState

.p2align 2
_grestore:
  LDG   x0, g_cg
  b     _CGContextRestoreGState

// _shadow(x0 = CGColor, d0 = dy (negative = down), d1 = blur)
.p2align 2
_shadow:
  mov   x1, x0
  fmov  d2, d1
  fmov  d1, d0
  movi  d0, #0
  LDG   x0, g_cg
  b     _CGContextSetShadowWithColor

// _rrect / _rrect_stroke / _rrect_clip(d0-d3 = rect, d4 = corner radius)
.p2align 2
_rrect:
  mov   x0, #0
  b     _rrect_path
.p2align 2
_rrect_stroke:
  mov   x0, #1
  b     _rrect_path
.p2align 2
_rrect_clip:
  mov   x0, #2
.p2align 2
_rrect_path:
  stp   x29, x30, [sp, #-32]!
  mov   x29, sp
  stp   x19, x20, [sp, #16]
  mov   x20, x0
  fmov  d5, d4
  mov   x0, #0
  bl    _CGPathCreateWithRoundedRect
  mov   x19, x0
  LDG   x0, g_cg
  mov   x1, x19
  bl    _CGContextAddPath
  LDG   x0, g_cg
  cbz   x20, 1f
  cmp   x20, #1
  b.ne  2f
  bl    _CGContextStrokePath
  b     3f
2:
  bl    _CGContextClip
  b     3f
1:
  bl    _CGContextFillPath
3:
  mov   x0, x19
  bl    _CGPathRelease
  ldp   x19, x20, [sp, #16]
  ldp   x29, x30, [sp], #32
  ret

// _box(d0-d3 = rect, d4 = radius, x0 = fill colour, x1 = border colour or 0,
//      d5 = border width): a rounded box with a border inside its edge
.p2align 2
_box:
  ENTER
  fmov  d8, d0
  fmov  d9, d1
  fmov  d10, d2
  fmov  d11, d3
  fmov  d12, d4
  fmov  d13, d5
  mov   x19, x1
  bl    _setfill
  fmov  d0, d8
  fmov  d1, d9
  fmov  d2, d10
  fmov  d3, d11
  fmov  d4, d12
  bl    _rrect
  cbz   x19, 9f
  mov   x0, x19
  bl    _setstroke
  LDG   x0, g_cg
  fmov  d0, d13
  bl    _CGContextSetLineWidth
  fmov  d14, #0.5
  fmul  d14, d13, d14
  fadd  d0, d8, d14
  fadd  d1, d9, d14
  fsub  d2, d10, d13
  fsub  d3, d11, d13
  fsub  d4, d12, d14
  bl    _rrect_stroke
9:
  LEAVE

// _ovalstroke(d0-d3 = rect, x0 = colour, d4 = line width)
.p2align 2
_ovalstroke:
  ENTER
  fmov  d8, d0
  fmov  d9, d1
  fmov  d10, d2
  fmov  d11, d3
  fmov  d12, d4
  bl    _setstroke
  LDG   x0, g_cg
  fmov  d0, d12
  bl    _CGContextSetLineWidth
  fmov  d13, #0.5
  fmul  d13, d12, d13
  fadd  d0, d8, d13
  fadd  d1, d9, d13
  fsub  d2, d10, d12
  fsub  d3, d11, d12
  LDG   x0, g_cg
  bl    _CGContextStrokeEllipseInRect
  LEAVE

// _hill(x0 = shape, d0/d1 = origin, d2/d3 = scale): a filled hill made of
// Bezier curves; shape = width, height, start x, y, count, then per curve
// cp1 x, y, cp2 x, y, end x, y (all doubles but count)
.p2align 2
_hill:
  ENTER
  mov   x19, x0
  fmov  d8, d0
  fmov  d9, d1
  fmov  d10, d2
  fmov  d11, d3
  LDG   x20, g_cg
  ldr   d0, [x19, #16]
  fmadd d0, d0, d10, d8
  ldr   d1, [x19, #24]
  fmadd d1, d1, d11, d9
  mov   x0, x20
  bl    _CGContextMoveToPoint
  ldr   x21, [x19, #32]
  add   x22, x19, #40
1:
  ldp   d0, d1, [x22]
  ldp   d2, d3, [x22, #16]
  ldp   d4, d5, [x22, #32]
  fmadd d0, d0, d10, d8
  fmadd d1, d1, d11, d9
  fmadd d2, d2, d10, d8
  fmadd d3, d3, d11, d9
  fmadd d4, d4, d10, d8
  fmadd d5, d5, d11, d9
  mov   x0, x20
  bl    _CGContextAddCurveToPoint
  add   x22, x22, #48
  subs  x21, x21, #1
  b.ne  1b
  ldr   d0, [x19]
  fmadd d0, d0, d10, d8
  ldr   d1, [x19, #8]
  fmadd d1, d1, d11, d9
  mov   x0, x20
  bl    _CGContextAddLineToPoint
  fmov  d0, d8
  ldr   d1, [x19, #8]
  fmadd d1, d1, d11, d9
  mov   x0, x20
  bl    _CGContextAddLineToPoint
  mov   x0, x20
  bl    _CGContextClosePath
  mov   x0, x20
  bl    _CGContextFillPath
  LEAVE

// _text(x0 = NSString, x1 = style, d0/d1 = top-left)
.p2align 2
_text:
  stp   x29, x30, [sp, #-16]!
  mov   x29, sp
  ADR   x9, g_styles
  ldr   x2, [x9, x1, lsl #3]
  SEND  drawAtPoint
  ldp   x29, x30, [sp], #16
  ret

// _textw(x0 = NSString, x1 = style) -> d0 = width, d1 = height
.p2align 2
_textw:
  stp   x29, x30, [sp, #-16]!
  mov   x29, sp
  ADR   x9, g_styles
  ldr   x2, [x9, x1, lsl #3]
  SEND  sizeWithAttributes
  ldp   x29, x30, [sp], #16
  ret

// _textc(x0 = NSString, x1 = style, d0 = centre x, d1 = top)
.p2align 2
_textc:
  ENTER
  mov   x19, x0
  mov   x20, x1
  fmov  d8, d0
  fmov  d9, d1
  bl    _textw
  fmov  d1, #0.5
  fmul  d0, d0, d1
  fsub  d0, d8, d0
  fmov  d1, d9
  mov   x0, x19
  mov   x1, x20
  bl    _text
  LEAVE

// _symbol(x0 = icon, x1 = colour, d0-d3 = box, d4 = size): one of our own
// vector icons, drawn on a 24-unit grid scaled to 1.3 x size and centred in
// the box. An icon is a list of drawing steps (see icon macros below).
.p2align 2
_symbol:
  ENTER
  mov   x19, x0
  mov   x20, x1
  FD    d5, K_ICON
  fmul  d8, d4, d5                          // d8 = side
  fmov  d5, #0.5
  fsub  d6, d2, d8
  fmadd d10, d6, d5, d0                     // x
  fsub  d6, d3, d8
  fmadd d11, d6, d5, d1                     // y
  FI    d6, 24
  fdiv  d9, d8, d6                          // scale
  bl    _gsave
  LDG   x21, g_cg
  mov   x0, x21
  fmov  d0, d10
  fmov  d1, d11
  bl    _CGContextTranslateCTM
  mov   x0, x21
  fmov  d0, d9
  fmov  d1, d9
  bl    _CGContextScaleCTM
  mov   x0, x21
  mov   w1, #1                              // round caps and joins
  bl    _CGContextSetLineCap
  mov   x0, x21
  mov   w1, #1
  bl    _CGContextSetLineJoin
  mov   x22, x20
Lsy_colour:
  mov   x0, x22
  bl    _setfill
  mov   x0, x22
  bl    _setstroke
Lsy_next:
  ldr   x9, [x19], #8
  cbz   x9, Lsy_done
  mov   x0, x21
  cmp   x9, #1
  b.ne  1f
  ldp   d0, d1, [x19], #16
  bl    _CGContextMoveToPoint
  b     Lsy_next
1:
  cmp   x9, #2
  b.ne  2f
  ldp   d0, d1, [x19], #16
  bl    _CGContextAddLineToPoint
  b     Lsy_next
2:
  cmp   x9, #3
  b.ne  3f
  ldp   d0, d1, [x19], #16
  ldp   d2, d3, [x19], #16
  ldp   d4, d5, [x19], #16
  bl    _CGContextAddCurveToPoint
  b     Lsy_next
3:
  cmp   x9, #4
  b.ne  4f
  bl    _CGContextClosePath
  b     Lsy_next
4:
  cmp   x9, #5
  b.ne  5f
  ldp   d0, d1, [x19], #16                  // centre
  ldp   d2, d3, [x19], #16                  // radius, from (radians)
  ldr   d4, [x19], #8                       // to
  mov   w1, #0
  bl    _CGContextAddArc
  b     Lsy_next
5:
  cmp   x9, #6
  b.ne  6f
  ldp   d0, d1, [x19], #16
  ldp   d2, d3, [x19], #16
  bl    _CGContextAddEllipseInRect
  b     Lsy_next
6:
  cmp   x9, #7
  b.ne  7f
  bl    _CGContextFillPath
  b     Lsy_next
7:
  cmp   x9, #8
  b.ne  8f
  ldr   d0, [x19], #8
  bl    _CGContextSetLineWidth
  mov   x0, x21
  bl    _CGContextStrokePath
  b     Lsy_next
8:
  cmp   x9, #9
  b.ne  9f
  ldp   d0, d1, [x19], #16
  ldp   d2, d3, [x19], #16
  ldr   d4, [x19], #8
  fmov  d5, d4
  mov   x0, #0
  bl    _CGPathCreateWithRoundedRect
  mov   x23, x0
  mov   x0, x21
  mov   x1, x23
  bl    _CGContextAddPath
  mov   x0, x23
  bl    _CGPathRelease
  b     Lsy_next
9:                                          // 10: the second colour
  LDG   x22, g_sym2
  cbnz  x22, Lsy_colour
  mov   x22, x20
  b     Lsy_colour
Lsy_done:
  bl    _grestore
  LEAVE

// _hit(d0-d3 = rect, x0 = action, x1 = argument): remember a clickable area
.p2align 2
_hit:
  ADR   x10, g_nhits
  ldr   x11, [x10]
  cmp   x11, #MAXHITS
  b.hs  1f
  ADR   x12, g_hits
  mov   x13, #HIT_SIZE
  madd  x12, x11, x13, x12
  stp   d0, d1, [x12]
  stp   d2, d3, [x12, #16]
  stp   x0, x1, [x12, #32]
  add   x11, x11, #1
  str   x11, [x10]
1:
  ret

// _bubble(x0 = website, d0/d1 = top-left, d2 = diameter): its initial in a
// coloured circle with a white ring
.p2align 2
_bubble:
  ENTER
  mov   x19, x0
  fmov  d8, d0
  fmov  d9, d1
  fmov  d10, d2
  ADR   x0, C_white
  bl    _setfill
  fmov  d0, d8
  fmov  d1, d9
  fmov  d2, d10
  fmov  d3, d10
  bl    _filloval
  mov   x0, x19
  SEND  length
  mov   x20, x0
  mov   x21, #0
  cbz   x20, 1f
  mov   x0, x19
  mov   x2, #0
  SEND  characterAtIndex
  and   x21, x0, #7
1:
  ADR   x9, site_colors
  add   x0, x9, x21, lsl #5
  bl    _setfill
  fmov  d11, #2.0
  fadd  d0, d8, d11
  fadd  d1, d9, d11
  fsub  d2, d10, d11
  fsub  d2, d2, d11
  fmov  d3, d2
  bl    _filloval
  ADR   x22, s_q
  cbz   x20, 2f
  mov   x0, x19
  mov   x2, #1
  SEND  substringToIndex
  SEND  uppercaseString
  mov   x22, x0
2:
  mov   x0, x22
  mov   x1, #6
  bl    _textw
  fmov  d11, #0.5
  fsub  d2, d10, d0
  fmul  d2, d2, d11
  fadd  d0, d8, d2
  fsub  d3, d10, d1
  fmul  d3, d3, d11
  fadd  d1, d9, d3
  mov   x0, x22
  mov   x1, #6
  bl    _text
  LEAVE

// ---------------------------------------------------------------------------
// The view
// ---------------------------------------------------------------------------

// drawRect: everything, top to bottom
.p2align 2
_mv_draw:
  ENTER
  mov   x19, x0
  LDCLS x0, NSGraphicsContext
  SEND  currentContext
  SEND  CGContext
  STG   x0, g_cg, x9
  ADR   x9, g_nhits
  str   xzr, [x9]
  bl    _draw_header
  ADR   x0, C_cream
  bl    _setfill
  RECTI 0, 160, 640, 288
  bl    _fillrect
  LDG   x9, g_screen
  cbnz  x9, 1f
  bl    _draw_home
  b     2f
1:
  bl    _draw_edit
2:
  bl    _draw_bar
  LDG   x9, g_toast
  cbz   x9, 3f
  bl    _draw_toast
3:
  LDG   x0, g_win
  mov   x2, x19
  SEND  invalidateCursorRectsForView
  LEAVE

// the sky: colours follow the time of day; fireflies; hills; greeting
.p2align 2
_draw_header:
  ENTER
  bl    _hour
  mov   x19, #3                             // night
  cmp   x0, #5
  b.lo  1f
  mov   x19, #0                             // morning
  cmp   x0, #12
  b.lo  1f
  mov   x19, #1                             // afternoon
  cmp   x0, #17
  b.lo  1f
  mov   x19, #2                             // evening
  cmp   x0, #21
  b.lo  1f
  mov   x19, #3
1:
  ADR   x20, palettes
  mov   x9, #PAL_SIZE
  madd  x20, x19, x9, x20

  LDG   x0, g_space
  mov   x1, x20
  ADR   x2, sky_locs
  mov   x3, #3
  bl    _CGGradientCreateWithColorComponents
  mov   x21, x0
  bl    _gsave
  RECTI 0, 0, 640, 160
  LDG   x0, g_cg
  bl    _CGContextClipToRect
  LDG   x0, g_cg
  mov   x1, x21
  movi  d0, #0
  movi  d1, #0
  movi  d2, #0
  FI    d3, 160
  mov   x2, #0
  bl    _CGContextDrawLinearGradient
  bl    _grestore
  mov   x0, x21
  bl    _CGGradientRelease

  ldr   x9, [x20, #P_STARS]
  cbz   x9, 3f
  ADR   x0, C_star
  bl    _setfill
  ADR   x21, stars
  mov   x22, #NSTARS
2:
  ldp   d8, d9, [x21]
  ldr   d10, [x21, #16]
  fsub  d0, d8, d10
  fsub  d1, d9, d10
  fadd  d2, d10, d10
  fmov  d3, d2
  bl    _filloval
  add   x21, x21, #24
  subs  x22, x22, #1
  b.ne  2b
3:
  ldp   d0, d1, [x20, #P_ORB]               // sun or moon, with a glow
  ldr   d2, [x20, #P_ORB+16]
  FD    d3, K_GLOW
  LDG   x0, g_cg
  bl    _CGContextSetRGBFillColor
  ldp   d8, d9, [x20, #P_ORBXY]
  ldr   d10, [x20, #P_ORBXY+16]
  FD    d11, K_GLOW_R
  fmul  d12, d10, d11
  fsub  d0, d8, d12
  fsub  d1, d9, d12
  fadd  d2, d12, d12
  fmov  d3, d2
  bl    _filloval
  add   x0, x20, #P_ORB
  bl    _setfill
  fsub  d0, d8, d10
  fsub  d1, d9, d10
  fadd  d2, d10, d10
  fmov  d3, d2
  bl    _filloval

  ldr   x9, [x20, #P_STARS]                 // minmini: fireflies, after dusk
  cbz   x9, 5f
  ADR   x21, flies
  mov   x22, #NFLIES
4:
  ldp   d8, d9, [x21]
  ADR   x0, C_flyglow
  bl    _setfill
  FI    d10, 6
  fsub  d0, d8, d10
  fsub  d1, d9, d10
  FI    d2, 12
  FI    d3, 12
  bl    _filloval
  ADR   x0, C_fly
  bl    _setfill
  FD    d10, K_FLY_R
  fsub  d0, d8, d10
  fsub  d1, d9, d10
  fadd  d2, d10, d10
  fmov  d3, d2
  bl    _filloval
  add   x21, x21, #16
  subs  x22, x22, #1
  b.ne  4b
5:
  add   x0, x20, #P_HILL1
  bl    _setfill
  ADR   x0, hill_head_back
  movi  d0, #0
  movi  d1, #0
  fmov  d2, #1.0
  fmov  d3, #1.0
  bl    _hill
  add   x0, x20, #P_HILL2
  bl    _setfill
  ADR   x0, hill_head_front
  movi  d0, #0
  movi  d1, #0
  fmov  d2, #1.0
  fmov  d3, #1.0
  bl    _hill

  ADR   x9, greetings
  ldr   x0, [x9, x19, lsl #3]
  mov   x1, #0
  FI    d0, 32
  FI    d1, 42
  bl    _text
  ADR   x0, s_caption
  mov   x1, #1
  FI    d0, 34
  FI    d1, 84
  bl    _text
  ADR   x0, s_sym_sparkles                  // the brand, top right
  ADR   x1, C_gold
  RECTI 546, 6, 18, 18
  FI    d4, 13
  bl    _symbol
  ADR   x0, s_brand
  mov   x1, #2
  FI    d0, 568
  FI    d1, 5
  bl    _text
  ADR   x0, s_feedback                      // Feedback: a small light button
  mov   x1, #14
  bl    _textw
  FI    d1, 24
  fadd  d8, d0, d1                          // its width
  FI    d9, 534
  fsub  d9, d9, d8                          // x: ends 12 before the sparkle
  ADR   x0, C_pill
  bl    _setfill
  fmov  d0, d9
  FI    d1, 5
  fmov  d2, d8
  FI    d3, 22
  FI    d4, 11
  bl    _rrect
  ADR   x0, s_feedback
  mov   x1, #14
  FI    d0, 12
  fadd  d0, d9, d0
  FI    d1, 8
  bl    _text
  fmov  d0, d9
  FI    d1, 3
  fmov  d2, d8
  FI    d3, 26
  mov   x0, #A_FEEDBACK
  mov   x1, #0
  bl    _hit
  LEAVE

// a card's little scene: sky, sun or moon, two hills
// (x0 = moment, d0/d1 = card top-left)
.p2align 2
_draw_scene:
  ENTER
  ADR   x19, scenes
  mov   x9, #144
  madd  x19, x0, x9, x19
  fmov  d8, d0
  fmov  d9, d1
  mov   x0, x19
  bl    _setfill
  fmov  d0, d8
  fmov  d1, d9
  FI    d2, 188
  FI    d3, 62
  bl    _fillrect
  add   x0, x19, #32
  bl    _setfill
  FD    d10, K_SX
  FD    d11, K_SY
  ldp   d12, d13, [x19, #128]
  fmadd d12, d12, d10, d8
  fmadd d13, d13, d11, d9
  FI    d14, 13
  fsub  d0, d12, d14
  fsub  d1, d13, d14
  FI    d2, 26
  FI    d3, 26
  bl    _filloval
  add   x0, x19, #64
  bl    _setfill
  ADR   x0, hill_card1
  fmov  d0, d8
  fmov  d1, d9
  fmov  d2, d10
  fmov  d3, d11
  bl    _hill
  add   x0, x19, #96
  bl    _setfill
  ADR   x0, hill_card2
  fmov  d0, d8
  fmov  d1, d9
  fmov  d2, d10
  fmov  d3, d11
  bl    _hill
  LEAVE

// home: three moment cards
.p2align 2
_draw_home:
  ENTER
  ADR   x0, s_moments
  mov   x1, #3
  FI    d0, 24
  FI    d1, 172
  bl    _text
  mov   x19, #0
Lh_card:
  mov   x9, #202
  mul   x9, x19, x9
  add   x9, x9, #24
  scvtf d8, x9                              // d8 = card x
  FI    d9, 206                             // d9 = card y
  fmov  d0, d8
  fmov  d1, d9
  FI    d2, 188
  FI    d3, 214
  mov   x0, #A_EDIT
  mov   x1, x19
  bl    _hit

  bl    _gsave                              // card, with a soft shadow
  LDG   x0, g_shadow_col
  FI    d0, -2
  FI    d1, 10
  bl    _shadow
  ADR   x0, C_white
  bl    _setfill
  fmov  d0, d8
  fmov  d1, d9
  FI    d2, 188
  FI    d3, 214
  FI    d4, 16
  bl    _rrect
  bl    _grestore

  bl    _gsave                              // its scene, in the rounded top
  fmov  d0, d8
  fmov  d1, d9
  FI    d2, 188
  FI    d3, 214
  FI    d4, 16
  bl    _rrect_clip
  mov   x0, x19
  fmov  d0, d8
  fmov  d1, d9
  bl    _draw_scene
  bl    _grestore

  mov   x0, x19                             // name
  ADR   x1, s_key_name
  bl    _mget
  mov   x1, #4
  OFF   d0, d8, 14
  OFF   d1, d9, 74
  bl    _text

  ADR   x0, C_chip                          // edit (pencil)
  bl    _setfill
  OFF   d0, d8, 144
  OFF   d1, d9, 70
  FI    d2, 30
  FI    d3, 30
  bl    _filloval
  ADR   x0, s_sym_pencil
  ADR   x1, C_grey
  OFF   d0, d8, 144
  OFF   d1, d9, 70
  FI    d2, 30
  FI    d3, 30
  FI    d4, 12
  bl    _symbol

  mov   x0, x19                             // its websites, as initials
  ADR   x1, s_key_urls
  bl    _mget
  bl    _sites
  mov   x21, x0
  SEND  count
  mov   x22, x0
  mov   x9, #4
  cmp   x22, #4
  csel  x23, x22, x9, lo                    // x23 = how many bubbles
  mov   x24, #0
1:
  cmp   x24, x23
  b.hs  2f
  mov   x0, x21
  mov   x2, x24
  SEND  objectAtIndex
  bl    _host
  mov   x9, #20
  mul   x9, x24, x9
  add   x9, x9, #14
  scvtf d0, x9
  fadd  d0, d8, d0
  OFF   d1, d9, 108
  FI    d2, 26
  bl    _bubble
  add   x24, x24, #1
  b     1b
2:
  cbnz  x22, 3f
  ADR   x0, s_nosites
  b     5f
3:
  cmp   x22, #1
  b.ne  4f
  ADR   x0, s_onesite
  b     5f
4:
  ADR   x0, s_fmt_sites
  mov   x1, x22
  bl    _format2
5:
  mov   x1, #5
  mov   x9, #20
  mul   x9, x23, x9
  add   x9, x9, #14
  cbz   x23, 6f
  add   x9, x9, #12
6:
  scvtf d0, x9
  fadd  d0, d8, d0
  OFF   d1, d9, 114
  bl    _text

  ADR   x0, s_sym_clock                     // when it opens
  ADR   x1, C_grey
  OFF   d0, d8, 14
  OFF   d1, d9, 170
  FI    d2, 14
  FI    d3, 14
  FI    d4, 11
  bl    _symbol
  mov   x0, x19
  bl    _when_label
  mov   x1, #5
  OFF   d0, d8, 32
  OFF   d1, d9, 169
  bl    _text

  bl    _gsave                              // play
  LDG   x0, g_shadow_acc
  FI    d0, -3
  FI    d1, 8
  bl    _shadow
  ADR   x0, C_accent
  bl    _setfill
  OFF   d0, d8, 128
  OFF   d1, d9, 154
  FI    d2, 46
  FI    d3, 46
  bl    _filloval
  bl    _grestore
  ADR   x0, s_sym_play
  ADR   x1, C_white
  OFF   d0, d8, 130
  OFF   d1, d9, 154
  FI    d2, 46
  FI    d3, 46
  FI    d4, 16
  bl    _symbol
  OFF   d0, d8, 128
  OFF   d1, d9, 154
  FI    d2, 46
  FI    d3, 46
  mov   x0, #A_PLAY
  mov   x1, x19
  bl    _hit

  add   x19, x19, #1
  cmp   x19, #NMOMENTS
  b.lo  Lh_card
  LEAVE

// the bar along the bottom: browsers (their own icons), and tabs / window /
// private
.p2align 2
_draw_bar:
  ENTER
  ADR   x0, C_white
  bl    _setfill
  RECTI 0, 448, 640, 72
  bl    _fillrect
  ADR   x0, C_line
  bl    _setfill
  RECTI 0, 448, 640, 1
  bl    _fillrect
  mov   x19, #0                             // browser
  mov   x20, #24                            // x
  mov   x21, #0                             // shown so far
Lb_loop:
  ADR   x9, g_icons
  ldr   x22, [x9, x19, lsl #3]
  cbz   x22, Lb_next
  cmp   x21, #6
  b.hs  Lb_modes
  scvtf d8, x20
  LDG   x9, g_browser
  cmp   x9, x19
  b.ne  1f
  ADR   x0, C_accent_soft
  bl    _setfill
  fmov  d0, d8
  FI    d1, 462
  FI    d2, 44
  FI    d3, 44
  bl    _filloval
  ADR   x0, C_accent
  fmov  d0, d8
  FI    d1, 462
  FI    d2, 44
  FI    d3, 44
  fmov  d4, #2.0
  bl    _ovalstroke
1:
  mov   x0, x22
  OFF   d0, d8, 6
  FI    d1, 468
  FI    d2, 32
  FI    d3, 32
  SEND  drawInRect
  fmov  d0, d8
  FI    d1, 462
  FI    d2, 44
  FI    d3, 44
  mov   x0, #A_BROWSER
  mov   x1, x19
  bl    _hit
  add   x20, x20, #52
  add   x21, x21, #1
Lb_next:
  add   x19, x19, #1
  cmp   x19, #NBROWSERS
  b.lo  Lb_loop

Lb_modes:
  ADR   x0, C_chip
  bl    _setfill
  RECTI 350, 460, 266, 48
  FI    d4, 14
  bl    _rrect
  mov   x19, #0
2:
  mov   x9, #86
  mul   x9, x19, x9
  add   x9, x9, #354
  scvtf d8, x9
  LDG   x9, g_mode
  cmp   x9, x19
  cset  x20, eq
  cbz   x20, 3f
  bl    _gsave
  LDG   x0, g_shadow_col
  FI    d0, -1
  FI    d1, 3
  bl    _shadow
  ADR   x0, C_white
  bl    _setfill
  fmov  d0, d8
  FI    d1, 464
  FI    d2, 86
  FI    d3, 40
  FI    d4, 10
  bl    _rrect
  bl    _grestore
3:
  ADR   x9, mode_syms
  ldr   x0, [x9, x19, lsl #3]
  ADR   x1, C_ink
  ADR   x9, C_grey
  cmp   x20, #0
  csel  x1, x1, x9, ne
  OFF   d0, d8, 10
  FI    d1, 476
  FI    d2, 16
  FI    d3, 16
  FI    d4, 13
  bl    _symbol
  ADR   x9, mode_labels
  ldr   x0, [x9, x19, lsl #3]
  mov   x1, #11
  sub   x1, x1, x20
  OFF   d0, d8, 32
  FI    d1, 475
  bl    _text
  fmov  d0, d8
  FI    d1, 464
  FI    d2, 86
  FI    d3, 40
  mov   x0, #A_MODE
  mov   x1, x19
  bl    _hit
  add   x19, x19, #1
  cmp   x19, #3
  b.lo  2b
  LEAVE

// edit a moment: its name, its websites, and when it opens by itself
.p2align 2
_draw_edit:
  ENTER
  LDG   x19, g_edit
  ADR   x0, C_white                         // back
  bl    _setfill
  RECTI 24, 174, 34, 34
  bl    _filloval
  ADR   x0, C_border
  RECTI 24, 174, 34, 34
  fmov  d4, #1.5
  bl    _ovalstroke
  ADR   x0, s_sym_back
  ADR   x1, C_ink
  RECTI 23, 174, 34, 34
  FI    d4, 13
  bl    _symbol
  RECTI 24, 174, 34, 34
  mov   x0, #A_BACK
  mov   x1, #0
  bl    _hit

  RECTI 66, 174, 262, 34                    // the name's box (the text field
  FI    d4, 10                              // sits inside it)
  ADR   x0, C_white
  ADR   x1, C_border
  fmov  d5, #1.5
  bl    _box

  mov   x0, x19                             // websites, as chips that wrap
  ADR   x1, s_key_urls
  bl    _mget
  bl    _sites
  mov   x20, x0
  SEND  count
  mov   x21, x0
  cbnz  x21, 1f
  ADR   x0, s_empty_moment
  mov   x1, #5
  FI    d0, 24
  FI    d1, 228
  bl    _text
1:
  mov   x22, #0
  FI    d8, 24                              // d8/d9 = where the next chip goes
  FI    d9, 222
Le_chip:
  cmp   x22, x21
  b.hs  Le_add
  mov   x0, x20
  mov   x2, x22
  SEND  objectAtIndex
  bl    _host
  mov   x23, x0
  mov   x1, #8
  bl    _textw
  FI    d10, 62
  fadd  d10, d0, d10                        // d10 = chip width
  FI    d11, 304
  fcmp  d10, d11
  fcsel d10, d11, d10, gt
  fadd  d12, d8, d10
  FI    d11, 328
  fcmp  d12, d11
  b.le  2f
  FI    d11, 24
  fcmp  d8, d11
  b.le  2f
  FI    d8, 24                              // next row
  OFF   d9, d9, 36
2:
  FI    d11, 330
  fcmp  d9, d11
  b.gt  Le_more
  fmov  d0, d8
  fmov  d1, d9
  fmov  d2, d10
  FI    d3, 30
  FI    d4, 15
  ADR   x0, C_white
  ADR   x1, C_border2
  fmov  d5, #1.0
  bl    _box
  mov   x0, x23
  OFF   d0, d8, 4
  OFF   d1, d9, 4
  FI    d2, 22
  bl    _bubble
  mov   x0, x23
  mov   x1, #8
  OFF   d0, d8, 32
  OFF   d1, d9, 6
  bl    _text
  ADR   x0, s_sym_x
  ADR   x1, C_grey2
  fadd  d0, d8, d10
  FI    d11, 25
  fsub  d0, d0, d11
  OFF   d1, d9, 7
  FI    d2, 16
  FI    d3, 16
  FI    d4, 10
  bl    _symbol
  fadd  d0, d8, d10
  FI    d11, 30
  fsub  d0, d0, d11
  fmov  d1, d9
  FI    d2, 30
  FI    d3, 30
  mov   x0, #A_REMOVE
  mov   x1, x22
  bl    _hit
  fadd  d8, d8, d10
  OFF   d8, d8, 6
  add   x22, x22, #1
  b     Le_chip
Le_more:
  ADR   x0, s_fmt_more
  sub   x1, x21, x22
  bl    _format2
  mov   x1, #5
  FI    d0, 26
  FI    d1, 372
  bl    _text

Le_add:
  RECTI 24, 398, 236, 40                    // "Add a website" box + Add
  FI    d4, 10
  ADR   x0, C_field
  ADR   x1, C_border3
  fmov  d5, #1.5
  bl    _box
  ADR   x0, C_navy
  bl    _setfill
  RECTI 268, 398, 60, 40
  FI    d4, 10
  bl    _rrect
  ADR   x0, s_add
  mov   x1, #12
  FI    d0, 298
  FI    d1, 409
  bl    _textc
  RECTI 268, 398, 60, 40
  mov   x0, #A_ADD
  mov   x1, #0
  bl    _hit

  ADR   x0, s_openit                        // when it opens by itself
  mov   x1, #3
  FI    d0, 348
  FI    d1, 172
  bl    _text
  mov   x0, x19
  ADR   x1, s_key_when
  bl    _mint
  mov   x23, x0
  mov   x24, #0                             // x24 = the chosen row
  cmp   x23, #1
  b.ne  3f
  mov   x24, #1
3:
  cmp   x23, #WHEN_DAILY
  b.ne  4f
  mov   x24, #2
4:
  mov   x25, #3                             // x25 = 2/3/4: 15/30/60 minutes
  cmp   x23, #2
  b.lo  5f
  cmp   x23, #4
  b.hi  5f
  mov   x24, #3
  mov   x25, x23
5:
  mov   x22, #0
Le_row:
  mov   x9, #50
  mul   x9, x22, x9
  add   x9, x9, #204
  scvtf d9, x9
  cmp   x22, x24
  cset  x26, eq
  FI    d0, 348
  fmov  d1, d9
  FI    d2, 268
  FI    d3, 44
  FI    d4, 12
  fmov  d5, #1.5
  fmov  d6, #2.0
  ADR   x0, C_white
  ADR   x1, C_border2
  ADR   x9, C_selbg
  ADR   x10, C_accent
  cmp   x26, #0
  csel  x0, x9, x0, ne
  csel  x1, x10, x1, ne
  fcsel d5, d6, d5, ne
  bl    _box
  ADR   x0, C_icongrey
  ADR   x9, C_accent
  cmp   x26, #0
  csel  x0, x9, x0, ne
  bl    _setfill
  FI    d0, 357
  OFF   d1, d9, 9
  FI    d2, 26
  FI    d3, 26
  FI    d4, 8
  bl    _rrect
  ADR   x9, when_syms
  ldr   x0, [x9, x22, lsl #3]
  ADR   x1, C_white
  FI    d0, 357
  OFF   d1, d9, 9
  FI    d2, 26
  FI    d3, 26
  FI    d4, 12
  bl    _symbol
  ADR   x9, when_rows
  ldr   x0, [x9, x22, lsl #3]
  cmp   x22, #3
  b.ne  6f
  ADR   x9, every_labels
  sub   x10, x25, #2
  ldr   x0, [x9, x10, lsl #3]
6:
  mov   x1, #9
  FI    d0, 392
  OFF   d1, d9, 13
  bl    _text
  FI    d0, 348
  fmov  d1, d9
  FI    d2, 268
  FI    d3, 44
  mov   x0, #A_WHEN
  mov   x1, x22
  bl    _hit
  cmp   x22, #2
  b.ne  7f
  mov   x0, x19                             // every day at < 9:00 AM >
  ADR   x1, s_key_time
  bl    _mint
  bl    _time_title
  mov   x1, #13
  FI    d0, 553
  OFF   d1, d9, 13
  bl    _textc
  fmov  d0, d9
  FI    d1, 494
  mov   x0, #A_TIME
  bl    _stepper
7:
  cmp   x22, #3
  b.ne  8f
  fmov  d0, d9                              // every < 30 > minutes
  FI    d1, 562
  mov   x0, #A_EVERY
  bl    _stepper
8:
  add   x22, x22, #1
  cmp   x22, #4
  b.lo  Le_row
  LEAVE

// _stepper(d0 = row top, d1 = x of "<", x0 = action): < and > buttons
.p2align 2
_stepper:
  ENTER
  fmov  d8, d0
  fmov  d10, d1
  mov   x19, x0
  ADR   x0, s_sym_back
  ADR   x1, C_grey
  fmov  d0, d10
  OFF   d1, d8, 8
  FI    d2, 22
  FI    d3, 28
  FI    d4, 11
  bl    _symbol
  FI    d11, 4
  fsub  d0, d10, d11
  fmov  d1, d8
  FI    d2, 30
  FI    d3, 44
  mov   x0, x19
  mov   x1, #-1
  bl    _hit
  ADR   x0, s_sym_fwd
  ADR   x1, C_grey
  RECTI 590, 0, 22, 28
  OFF   d1, d8, 8
  FI    d4, 11
  bl    _symbol
  RECTI 586, 0, 30, 44
  fmov  d1, d8
  mov   x0, x19
  mov   x1, #1
  bl    _hit
  LEAVE

// a short message above the bottom bar
.p2align 2
_draw_toast:
  ENTER
  LDG   x19, g_toast
  mov   x0, x19
  mov   x1, #7
  bl    _textw
  FI    d9, 54
  fadd  d8, d0, d9                          // d8 = width
  FI    d9, 600
  fcmp  d8, d9
  fcsel d8, d9, d8, gt
  FI    d9, 640
  fsub  d9, d9, d8
  fmov  d10, #0.5
  fmul  d9, d9, d10                         // d9 = x
  bl    _gsave
  LDG   x0, g_shadow_col
  FI    d0, -3
  FI    d1, 10
  bl    _shadow
  LDG   x9, g_toast_err
  ADR   x0, C_ink
  ADR   x10, C_err
  cmp   x9, #0
  csel  x0, x10, x0, ne
  bl    _setfill
  fmov  d0, d9
  FI    d1, 392
  fmov  d2, d8
  FI    d3, 40
  FI    d4, 20
  bl    _rrect
  bl    _grestore
  LDG   x9, g_toast_err
  ADR   x0, s_sym_ok
  ADR   x10, s_sym_err
  ADR   x1, C_green
  ADR   x11, C_errfg
  cmp   x9, #0
  csel  x0, x10, x0, ne
  csel  x1, x11, x1, ne
  ADR   x12, C_ink
  ADR   x13, C_err
  csel  x12, x13, x12, ne
  STG   x12, g_sym2, x13
  OFF   d0, d9, 14
  FI    d1, 404
  FI    d2, 16
  FI    d3, 16
  FI    d4, 14
  bl    _symbol
  mov   x0, x19
  mov   x1, #7
  OFF   d0, d9, 38
  FI    d1, 403
  bl    _text
  LEAVE

// mouseDown: find what was clicked (last drawn wins), else drag the window
.p2align 2
_mv_mouse:
  ENTER
  mov   x19, x0
  mov   x20, x2
  mov   x0, x20
  SEND  locationInWindow
  mov   x0, x19
  mov   x2, #0
  SEND  convertPoint                        // to our flipped coordinates
  fmov  d8, d0
  fmov  d9, d1
  LDG   x21, g_nhits
  ADR   x22, g_hits
1:
  cbz   x21, 5f
  sub   x21, x21, #1
  mov   x9, #HIT_SIZE
  madd  x23, x21, x9, x22
  ldp   d0, d1, [x23]
  ldp   d2, d3, [x23, #16]
  fcmp  d8, d0
  b.lt  1b
  fcmp  d9, d1
  b.lt  1b
  fadd  d4, d0, d2
  fcmp  d8, d4
  b.ge  1b
  fadd  d4, d1, d3
  fcmp  d9, d4
  b.ge  1b
  ldp   x9, x0, [x23, #32]                  // action, argument
  ADR   x10, act_table
  ldr   x10, [x10, x9, lsl #3]
  blr   x10
  mov   x0, x19
  mov   x2, #1
  SEND  setNeedsDisplay
  b     9f
5:
  LDG   x0, g_win
  mov   x2, x20
  SEND  performWindowDragWithEvent
9:
  LEAVE

// keyDown: Esc goes back from the edit screen
.p2align 2
_mv_key:
  PROLOGUE
  mov   x19, x0
  mov   x0, x2
  SEND  keyCode
  and   x0, x0, #0xffff
  cmp   x0, #53
  b.ne  1f
  LDG   x9, g_screen
  cbz   x9, 1f
  bl    _act_back
  mov   x0, x19
  mov   x2, #1
  SEND  setNeedsDisplay
1:
  EPILOGUE

// resetCursorRects: a pointing hand over everything clickable
.p2align 2
_mv_cursors:
  ENTER
  mov   x19, x0
  LDCLS x0, NSCursor
  SEND  pointingHandCursor
  mov   x20, x0
  LDG   x21, g_nhits
  ADR   x22, g_hits
1:
  cbz   x21, 9f
  sub   x21, x21, #1
  mov   x9, #HIT_SIZE
  madd  x23, x21, x9, x22
  ldp   d0, d1, [x23]
  ldp   d2, d3, [x23, #16]
  mov   x0, x19
  mov   x2, x20
  SEND  addCursorRect
  b     1b
9:
  LEAVE

.p2align 2
_ret_yes:
  mov   w0, #1
  ret

.p2align 2
_mv_relieve:
  mov   x0, #0
  mov   x1, #0
  b     _malloc_zone_pressure_relief

.p2align 2
_mv_hide_toast:
  PROLOGUE
  LDG   x0, g_toast
  SEND  release
  ADR   x9, g_toast
  str   xzr, [x9]
  LDG   x0, g_view
  mov   x2, #1
  SEND  setNeedsDisplay
  mov   x0, #0                              // and hand back what the last
  mov   x1, #0                              // action used
  bl    _malloc_zone_pressure_relief
  EPILOGUE

.p2align 2
_mv_apply:                                  // the schedule, once clicks settle
  PROLOGUE
  LDG   x19, g_sched_moment
  mov   x0, x19
  ADR   x1, s_key_when
  bl    _mint
  mov   x20, x0
  mov   x0, x19
  ADR   x1, s_key_time
  bl    _mint
  mov   x21, x0
  mov   x0, x19
  ADR   x1, s_key_name
  bl    _mget
  mov   x3, x0
  mov   x0, x20
  mov   x1, x21
  mov   x2, x19
  bl    _apply_schedule
  bl    _toast
  EPILOGUE

.p2align 2
_mv_name_changed:                           // Return in the name box
  PROLOGUE
  bl    _commit_name
  bl    _save
  LDG   x0, g_view
  mov   x2, #1
  SEND  setNeedsDisplay
  EPILOGUE

.p2align 2
_mv_add_site:                               // Return in the website box
  PROLOGUE
  bl    _add_from_field
  LDG   x0, g_view
  mov   x2, #1
  SEND  setNeedsDisplay
  EPILOGUE

.p2align 2
_mv_will_terminate:
  PROLOGUE
  LDG   x9, g_screen
  cbz   x9, 1f
  bl    _commit_name
1:
  bl    _save
  EPILOGUE

// ---------------------------------------------------------------------------
// Actions (x0 = argument)
// ---------------------------------------------------------------------------
.p2align 2
_act_play:
  PROLOGUE
  ADR   x1, s_key_urls
  bl    _mget
  LDG   x1, g_browser
  LDG   x2, g_mode
  bl    _open_list
  bl    _toast
  EPILOGUE

.p2align 2
_act_edit:
  PROLOGUE
  mov   x19, x0
  STG   x19, g_edit, x9
  mov   x9, #1
  STG   x9, g_screen, x10
  LDG   x9, g_fname
  cbnz  x9, 1f
  bl    _fields_make
1:
  mov   x0, x19
  ADR   x1, s_key_name
  bl    _mget
  mov   x2, x0
  LDG   x0, g_fname
  SEND  setStringValue
  LDG   x0, g_fadd
  ADR   x2, s_empty
  SEND  setStringValue
  LDG   x0, g_fname
  mov   x2, #0
  SEND  setHidden
  LDG   x0, g_fadd
  mov   x2, #0
  SEND  setHidden
  LDG   x0, g_win
  LDG   x2, g_fadd
  SEND  makeFirstResponder
  EPILOGUE

.p2align 2
_act_back:
  PROLOGUE
  bl    _commit_name
  STG   xzr, g_screen, x9
  LDG   x0, g_fname
  mov   x2, #1
  SEND  setHidden
  LDG   x0, g_fadd
  mov   x2, #1
  SEND  setHidden
  bl    _save
  LDG   x0, g_win
  LDG   x2, g_view
  SEND  makeFirstResponder
  EPILOGUE

.p2align 2
_act_browser:
  PROLOGUE
  STG   x0, g_browser, x9
  mov   x19, x0
  bl    _save
  ADR   x9, browsers
  mov   x10, #BROWSER_SIZE
  madd  x9, x19, x10, x9
  ldr   x1, [x9, #B_SHORT]
  ADR   x0, s_fmt_browser
  bl    _format2
  mov   w1, #0
  bl    _toast
  EPILOGUE

.p2align 2
_act_mode:
  PROLOGUE
  STG   x0, g_mode, x9
  bl    _save
  EPILOGUE

// _act_when(x0 = row): when I tap / at start-up / every day / every N min
.p2align 2
_act_when:
  PROLOGUE
  mov   x19, x0
  LDG   x20, g_edit
  mov   x0, x20
  ADR   x1, s_key_when
  bl    _mint
  mov   x2, x19                             // rows 0, 1 map to themselves
  cmp   x19, #2
  b.lo  2f
  mov   x2, #WHEN_DAILY
  b.eq  2f
  mov   x2, #3                              // every: keep 15/30/60 if chosen
  cmp   x0, #2
  b.lo  2f
  cmp   x0, #4
  b.hi  2f
  mov   x2, x0
2:
  mov   x0, x20
  ADR   x1, s_key_when
  bl    _mseti
  bl    _sched_later
  EPILOGUE

// _act_time(x0 = -1 / +1): half an hour earlier / later
.p2align 2
_act_time:
  PROLOGUE
  mov   x19, x0
  LDG   x20, g_edit
  mov   x0, x20
  ADR   x1, s_key_time
  bl    _mint
  mov   x9, #30
  madd  x0, x19, x9, x0
  add   x0, x0, #1440
  mov   x9, #1440
  udiv  x10, x0, x9
  msub  x2, x10, x9, x0
  mov   x0, x20
  ADR   x1, s_key_time
  bl    _mseti
  mov   x0, x20
  ADR   x1, s_key_when
  mov   x2, #WHEN_DAILY
  bl    _mseti
  bl    _sched_later
  EPILOGUE

// _act_every(x0 = -1 / +1): 15 / 30 / 60 minutes, going round
.p2align 2
_act_every:
  PROLOGUE
  mov   x19, x0
  LDG   x20, g_edit
  mov   x0, x20
  ADR   x1, s_key_when
  bl    _mint
  mov   x2, #3
  cmp   x0, #2
  b.lo  1f
  cmp   x0, #4
  b.hi  1f
  add   x2, x0, x19
1:
  cmp   x2, #2
  mov   x9, #4
  csel  x2, x9, x2, lo
  cmp   x2, #4
  mov   x9, #2
  csel  x2, x9, x2, hi
  mov   x0, x20
  ADR   x1, s_key_when
  bl    _mseti
  bl    _sched_later
  EPILOGUE

// _act_remove(x0 = which website)
.p2align 2
_act_remove:
  PROLOGUE
  mov   x19, x0
  LDG   x20, g_edit
  mov   x0, x20
  ADR   x1, s_key_urls
  bl    _mget
  bl    _sites
  mov   x21, x0
  SEND  count
  cmp   x19, x0
  b.hs  1f
  mov   x0, x21
  mov   x2, x19
  SEND  removeObjectAtIndex
  mov   x0, x21
  ADR   x2, s_newline
  SEND  componentsJoinedByString
  mov   x2, x0
  mov   x0, x20
  ADR   x1, s_key_urls
  bl    _mset
  bl    _save
1:
  EPILOGUE

.p2align 2
_act_add:
  b     _add_from_field

// _act_feedback: the feedback page on the website, in the default browser
.p2align 2
_act_feedback:
  PROLOGUE
  LDCLS x0, NSURL
  ADR   x2, s_feedback_url
  SEND  URLWithString
  mov   x19, x0
  LDCLS x0, NSWorkspace
  SEND  sharedWorkspace
  mov   x2, x19
  SEND  openURL
  EPILOGUE

// _add_from_field: what's in the website box becomes websites (spaces,
// commas and new lines separate several pasted at once)
.p2align 2
_add_from_field:
  PROLOGUE
  LDG   x0, g_fadd
  SEND  stringValue
  mov   x19, x0
  LDCLS x0, NSCharacterSet
  ADR   x2, s_separators
  SEND  characterSetWithCharactersInString
  mov   x2, x0
  mov   x0, x19
  SEND  componentsSeparatedByCharactersInSet
  mov   x20, x0
  LDG   x21, g_edit
  mov   x0, x21
  ADR   x1, s_key_urls
  bl    _mget
  SEND  mutableCopy
  SEND  autorelease
  mov   x22, x0
  mov   x0, x20
  SEND  count
  mov   x23, x0
  mov   x24, #0
  mov   x25, #0                             // added any?
1:
  cmp   x24, x23
  b.hs  3f
  mov   x0, x20
  mov   x2, x24
  SEND  objectAtIndex
  mov   x26, x0
  SEND  length
  cbz   x0, 2f
  mov   x0, x22
  SEND  length
  cbz   x0, 4f
  mov   x0, x22
  ADR   x2, s_newline
  SEND  appendString
4:
  mov   x0, x22
  mov   x2, x26
  SEND  appendString
  mov   x25, #1
2:
  add   x24, x24, #1
  b     1b
3:
  cbz   x25, 5f
  mov   x0, x21
  ADR   x1, s_key_urls
  mov   x2, x22
  bl    _mset
  bl    _save
5:
  LDG   x0, g_fadd
  ADR   x2, s_empty
  SEND  setStringValue
  EPILOGUE

// _commit_name: the name box's text becomes the moment's name
.p2align 2
_commit_name:
  PROLOGUE
  LDG   x0, g_fname
  cbz   x0, 1f
  SEND  stringValue
  mov   x19, x0
  LDCLS x0, NSCharacterSet
  SEND  whitespaceAndNewlineCharacterSet
  mov   x2, x0
  mov   x0, x19
  SEND  stringByTrimmingCharactersInSet
  mov   x19, x0
  SEND  length
  cbz   x0, 1f
  LDG   x0, g_edit
  ADR   x1, s_key_name
  mov   x2, x19
  bl    _mset
1:
  EPILOGUE

// _fields_make: the two text boxes, made the first time a moment is edited
.p2align 2
_fields_make:
  ENTER
  LDCLS x0, NSTextField
  SEND  alloc
  RECTI 78, 181, 240, 20
  SEND  initWithFrame
  mov   x19, x0
  STG   x19, g_fname, x9
  bl    _field_style
  FI    d0, 15
  FD    d1, W_BOLD
  bl    _font
  mov   x2, x0
  mov   x0, x19
  SEND  setFont
  mov   x0, x19
  LDSEL x2, nameChanged
  bl    _field_target

  LDCLS x0, NSTextField
  SEND  alloc
  RECTI 36, 408, 214, 20
  SEND  initWithFrame
  mov   x19, x0
  STG   x19, g_fadd, x9
  bl    _field_style
  FI    d0, 14
  FD    d1, W_MEDIUM
  bl    _font
  mov   x2, x0
  mov   x0, x19
  SEND  setFont
  mov   x0, x19
  ADR   x2, s_add_hint
  SEND  setPlaceholderString
  mov   x0, x19
  LDSEL x2, addSite
  bl    _field_target
  LEAVE

// _field_style(x0 = text field): no border or background (we draw the box)
.p2align 2
_field_style:
  PROLOGUE
  mov   x19, x0
  mov   x2, #0
  SEND  setBezeled
  mov   x0, x19
  mov   x2, #0
  SEND  setBordered
  mov   x0, x19
  mov   x2, #0
  SEND  setDrawsBackground
  mov   x0, x19
  mov   x2, #1                              // NSFocusRingTypeNone
  SEND  setFocusRingType
  mov   x0, x19
  mov   x2, #1
  SEND  setUsesSingleLineMode
  mov   x0, x19
  SEND  cell
  mov   x2, #1
  SEND  setScrollable
  mov   x0, x19
  mov   x2, #1
  SEND  setHidden
  EPILOGUE

// _field_target(x0 = text field, x2 = action): Return calls the view
.p2align 2
_field_target:
  PROLOGUE
  mov   x19, x0
  SEND  setAction
  mov   x0, x19
  LDG   x2, g_view
  SEND  setTarget
  LDG   x0, g_view
  mov   x2, x19
  SEND  addSubview
  EPILOGUE

// _toast(x0 = message, w1 = 1 for a problem): show it for a few seconds
.p2align 2
_toast:
  PROLOGUE
  mov   x19, x0
  mov   w20, w1
  LDG   x0, g_toast
  cbz   x0, 1f
  SEND  release
1:
  mov   x0, x19
  SEND  copy
  STG   x0, g_toast, x9
  STG   x20, g_toast_err, x9
  LDCLS x0, NSObject
  LDG   x2, g_view
  LDSEL x3, hideToast
  mov   x4, #0
  SEND  cancelPreviousPerformRequestsWithTarget
  LDG   x0, g_view
  LDSEL x2, hideToast
  mov   x3, #0
  FD    d0, K_TOAST_SECS
  SEND  performSelector
  LDG   x0, g_view
  mov   x2, #1
  SEND  setNeedsDisplay
  EPILOGUE

// _sched_later: save, and apply the schedule after 0.6 s without clicks
.p2align 2
_sched_later:
  PROLOGUE
  bl    _save
  LDG   x9, g_edit
  STG   x9, g_sched_moment, x10
  LDCLS x0, NSObject
  LDG   x2, g_view
  LDSEL x3, applySchedule
  mov   x4, #0
  SEND  cancelPreviousPerformRequestsWithTarget
  LDG   x0, g_view
  LDSEL x2, applySchedule
  mov   x3, #0
  FD    d0, K_SETTLE_SECS
  SEND  performSelector
  EPILOGUE

// ---------------------------------------------------------------------------
// Data
// ---------------------------------------------------------------------------
.section __DATA,__data
.p2align 3
method_table:                               // selector, implementation, types
  .quad Lsel_drawRect,       _mv_draw,          cs_types_rect
  .quad Lsel_isFlipped,      _ret_yes,          cs_types_bool0
  .quad Lsel_acceptsFirstResponder, _ret_yes,   cs_types_bool0
  .quad Lsel_acceptsFirstMouse, _ret_yes,       cs_types_bool1
  .quad Lsel_mouseDown,      _mv_mouse,         cs_types_action
  .quad Lsel_keyDown,        _mv_key,           cs_types_action
  .quad Lsel_resetCursorRects, _mv_cursors,     cs_types_void
  .quad Lsel_hideToast,      _mv_hide_toast,    cs_types_action
  .quad Lsel_relieve,        _mv_relieve,       cs_types_action
  .quad Lsel_applySchedule,  _mv_apply,         cs_types_action
  .quad Lsel_nameChanged,    _mv_name_changed,  cs_types_action
  .quad Lsel_addSite,        _mv_add_site,      cs_types_action
  .quad Lsel_shouldTerminateAfterLastWindowClosed, _ret_yes, cs_types_bool1
  .quad Lsel_willTerminate,  _mv_will_terminate, cs_types_action

act_table:
  .quad _act_play, _act_edit, _act_back, _act_browser, _act_mode
  .quad _act_when, _act_time, _act_every, _act_remove, _act_add
  .quad _act_feedback

edit_items:                                 // title, action, key
  .quad s_undo,   Lsel_undo,      s_key_z
  .quad s_redo,   Lsel_redo,      s_key_Z
  .quad s_cut,    Lsel_cut,       s_key_x
  .quad s_copy,   Lsel_copy_,     s_key_c
  .quad s_paste,  Lsel_paste,     s_key_v
  .quad s_selall, Lsel_selectAll, s_key_a

browsers:
  .quad s_bn_default, 0,             s_bs_default, 0,           0,           0
  .quad s_bn_safari,  s_bid_safari,  s_bn_safari,  0,           0,           0
  .quad s_bn_chrome,  s_bid_chrome,  s_bs_chrome,  s_f_newwin2, s_f_incog,   0
  .quad s_bn_firefox, s_bid_firefox, s_bs_firefox, s_f_newwin1, s_f_ffpriv,  1
  .quad s_bn_edge,    s_bid_edge,    s_bs_edge,    s_f_newwin2, s_f_inpriv,  0
  .quad s_bn_brave,   s_bid_brave,   s_bn_brave,   s_f_newwin2, s_f_incog,   0
  .quad s_bn_opera,   s_bid_opera,   s_bn_opera,   s_f_newwin2, s_f_private, 0
  .quad s_bn_vivaldi, s_bid_vivaldi, s_bn_vivaldi, s_f_newwin2, s_f_incog,   0

first_moments:                              // name, websites, daily time
  .quad s_m_morning, s_u_morning, 480
  .quad s_m_work,    s_u_work,    540
  .quad s_m_evening, s_u_evening, 1140

greetings:
  .quad s_g_morning, s_g_afternoon, s_g_evening, s_g_evening
mode_labels:
  .quad s_mode_tabs, s_mode_window, s_mode_private
mode_syms:
  .quad s_sym_tabs, s_sym_window, s_sym_private
when_short:
  .quad s_w_tap, s_w_start, s_w_15, s_w_30, s_w_60
when_rows:
  .quad s_o_tap, s_o_start, s_o_daily, s_o_30
when_syms:
  .quad s_sym_tap, s_sym_power, s_sym_sun, s_sym_repeat
every_labels:
  .quad s_o_15, s_o_30, s_o_60
interval_seconds:
  .quad 900, 1800, 3600
sched_formats:
  .quad s_fmt_sched_15, s_fmt_sched_30, s_fmt_sched_60
opened_formats:                             // [mode][plural]
  .quad s_fmt_tabs1, s_fmt_tabsN, s_fmt_win1, s_fmt_winN, s_fmt_priv1, s_fmt_privN

launch_block:                               // ^(id, NSError *) { _launch_done(); }
  .quad __NSConcreteGlobalBlock
  .long 0x50000000                          // BLOCK_IS_GLOBAL | BLOCK_HAS_SIGNATURE
  .long 0
  .quad _launch_done
  .quad launch_block_desc
launch_block_desc:
  .quad 0, 32, cs_block_sig

// text styles: size, weight, colour
style_defs:
  .double 30, 0.40
  .quad C_white                             // 0 greeting
  .double 15, 0.23
  .quad C_lilac                             // 1 caption under it
  .double 15, 0.40
  .quad C_white                             // 2 brand
  .double 17, 0.40
  .quad C_ink                               // 3 headings
  .double 16, 0.40
  .quad C_ink                               // 4 card name
  .double 12, 0.30
  .quad C_grey                              // 5 small grey
  .double 11, 0.56
  .quad C_white                             // 6 initial in a bubble
  .double 14, 0.30
  .quad C_white                             // 7 message
  .double 13, 0.30
  .quad C_ink                               // 8 website chip
  .double 14, 0.30
  .quad C_ink                               // 9 option row
  .double 13, 0.30
  .quad C_ink                               // 10 chosen mode
  .double 13, 0.23
  .quad C_grey                              // 11 other modes
  .double 14, 0.30
  .quad C_white                             // 12 button
  .double 14, 0.40
  .quad C_accent                            // 13 time of day
  .double 13, 0.30
  .quad C_lilac                             // 14 small light text (Feedback)

.section __TEXT,__const
.p2align 3
W_MEDIUM:     .double 0.23
W_SEMIBOLD:   .double 0.30
W_BOLD:       .double 0.40
K_GLOW:       .double 0.18
K_GLOW_R:     .double 1.7
K_FLY_R:      .double 1.8
K_SX:         .double 0.854545              // card scene: 220x58 art -> 188x62
K_SY:         .double 1.068966
K_TOAST_SECS: .double 3.2
K_SETTLE_SECS: .double 0.6
K_RELIEF_SECS: .double 1.5
K_SHADOW_INK: .double 0.106, 0.122, 0.165, 0.16
K_SHADOW_ACC: .double 0.910, 0.349, 0.047, 0.40
sky_locs:     .double 0, 0.55, 1

// colours: r, g, b, a
C_white:       .double 1, 1, 1, 1
C_ink:         .double 0.106, 0.122, 0.165, 1
C_grey:        .double 0.357, 0.373, 0.420, 1
C_grey2:       .double 0.541, 0.557, 0.600, 1
C_lilac:       .double 0.953, 0.910, 1, 1
C_cream:       .double 0.969, 0.953, 0.933, 1
C_chip:        .double 0.949, 0.925, 0.894, 1
C_line:        .double 0.918, 0.890, 0.855, 1
C_border:      .double 0.847, 0.812, 0.769, 1
C_border2:     .double 0.902, 0.871, 0.831, 1
C_border3:     .double 0.788, 0.749, 0.698, 1
C_field:       .double 1, 0.992, 0.984, 1
C_accent:      .double 0.910, 0.349, 0.047, 1
C_accent_soft: .double 1, 0.945, 0.902, 1
C_selbg:       .double 1, 0.957, 0.925, 1
C_icongrey:    .double 0.604, 0.627, 0.675, 1
C_navy:        .double 0.118, 0.149, 0.314, 1
C_gold:        .double 1, 0.824, 0.478, 1
C_fly:         .double 1, 0.906, 0.627, 1
C_flyglow:     .double 1, 0.906, 0.627, 0.25
C_star:        .double 1, 1, 1, 0.75
C_pill:        .double 1, 1, 1, 0.18
C_err:         .double 0.608, 0.173, 0.173, 1
C_errfg:       .double 1, 0.706, 0.706, 1
C_green:       .double 0.490, 0.890, 0.627, 1
site_colors:
  .double 0.145, 0.388, 0.922, 1
  .double 0.055, 0.647, 0.914, 1
  .double 0.863, 0.149, 0.149, 1
  .double 0.086, 0.639, 0.290, 1
  .double 0.486, 0.227, 0.929, 1
  .double 0.918, 0.345, 0.047, 1
  .double 0.859, 0.153, 0.467, 1
  .double 0.051, 0.580, 0.533, 1

// sky by time of day: 3 gradient colours, back hill, front hill, sun/moon,
// its x, y, radius, and whether there are stars
palettes:
  // morning
  .double 0.118, 0.149, 0.314, 1,  0.427, 0.310, 0.612, 1,  0.949, 0.616, 0.353, 1
  .double 0.290, 0.298, 0.525, 1
  .double 0.173, 0.192, 0.400, 1
  .double 1, 0.824, 0.478, 1
  .double 520, 120, 36
  .quad 1
  // afternoon
  .double 0.184, 0.435, 0.839, 1,  0.369, 0.608, 0.918, 1,  0.749, 0.878, 1, 1
  .double 0.435, 0.639, 0.420, 1
  .double 0.247, 0.478, 0.290, 1
  .double 1, 0.957, 0.761, 1
  .double 450, 62, 22
  .quad 0
  // evening
  .double 0.141, 0.106, 0.302, 1,  0.541, 0.243, 0.478, 1,  0.941, 0.541, 0.365, 1
  .double 0.353, 0.239, 0.478, 1
  .double 0.180, 0.129, 0.314, 1
  .double 1, 0.702, 0.420, 1
  .double 505, 118, 32
  .quad 1
  // night
  .double 0.027, 0.043, 0.141, 1,  0.078, 0.102, 0.271, 1,  0.180, 0.204, 0.439, 1
  .double 0.149, 0.169, 0.361, 1
  .double 0.082, 0.094, 0.220, 1
  .double 0.961, 0.902, 0.722, 1
  .double 520, 50, 18
  .quad 1

.set NSTARS, 9
stars:                                      // x, y, radius
  .double 110, 22, 1.2,  240, 14, 1.0,  330, 48, 1.3,  430, 18, 1.1
  .double 600, 58, 1.4,  560, 96, 1.0,  20, 100, 1.1,  280, 120, 0.9
  .double 470, 70, 1.0
.set NFLIES, 7
flies:                                      // x, y
  .double 300, 40,  352, 74,  410, 32,  452, 98,  318, 112,  470, 56,  395, 124

hill_head_back:                             // width, height, start, curves
  .double 640, 160, 0, 122
  .quad 2
  .double 100, 92, 200, 134, 300, 110
  .double 400, 86, 500, 128, 640, 98
hill_head_front:
  .double 640, 160, 0, 142
  .quad 2
  .double 130, 120, 260, 156, 380, 138
  .double 480, 124, 570, 146, 640, 134
hill_card1:
  .double 220, 58, 0, 40
  .quad 2
  .double 40, 28, 80, 46, 120, 36
  .double 160, 26, 190, 40, 220, 32
hill_card2:
  .double 220, 58, 0, 50
  .quad 2
  .double 50, 40, 100, 56, 150, 48
  .double 180, 44, 200, 50, 220, 46

scenes:                                     // sky, sun/moon, hills, sun x, y
  .double 0.988, 0.851, 0.659, 1,  1, 0.702, 0.278, 1
  .double 0.957, 0.635, 0.380, 1,  0.906, 0.435, 0.318, 1
  .double 170, 30
  .double 0.749, 0.890, 0.961, 1,  1, 1, 1, 1
  .double 0.498, 0.702, 0.835, 1,  0.231, 0.431, 0.561, 1
  .double 52, 22
  .double 0.169, 0.184, 0.353, 1,  0.961, 0.902, 0.722, 1
  .double 0.290, 0.298, 0.525, 1,  0.118, 0.129, 0.282, 1
  .double 176, 20


// ---------------------------------------------------------------------------
// Icons: drawing steps on a 24 x 24 grid, y down
// ---------------------------------------------------------------------------
.macro I_M x, y
  .quad 1
  .double \x, \y
.endm
.macro I_L x, y
  .quad 2
  .double \x, \y
.endm
.macro I_C x1, y1, x2, y2, x, y
  .quad 3
  .double \x1, \y1, \x2, \y2, \x, \y
.endm
.macro I_Z
  .quad 4
.endm
.macro I_ARC cx, cy, r, a0, a1
  .quad 5
  .double \cx, \cy, \r, \a0, \a1
.endm
.macro I_OVAL x, y, w, h
  .quad 6
  .double \x, \y, \w, \h
.endm
.macro I_FILL
  .quad 7
.endm
.macro I_STROKE w
  .quad 8
  .double \w
.endm
.macro I_RR x, y, w, h, r
  .quad 9
  .double \x, \y, \w, \h, \r
.endm
.macro I_C2
  .quad 10
.endm
.macro I_END
  .quad 0
.endm

.section __TEXT,__const
.p2align 3
K_ICON: .double 1.3
s_sym_sparkles:                             // the Minora sparkle
  I_M 10, 5
  I_C 10.8, 10.5, 12.5, 12.2, 18, 13
  I_C 12.5, 13.8, 10.8, 15.5, 10, 21
  I_C 9.2, 15.5, 7.5, 13.8, 2, 13
  I_C 7.5, 12.2, 9.2, 10.5, 10, 5
  I_Z
  I_M 18.5, 1.5
  I_C 18.9, 4.3, 19.7, 5.1, 22.5, 5.5
  I_C 19.7, 5.9, 18.9, 6.7, 18.5, 9.5
  I_C 18.1, 6.7, 17.3, 5.9, 14.5, 5.5
  I_C 17.3, 5.1, 18.1, 4.3, 18.5, 1.5
  I_Z
  I_FILL
  I_END
s_sym_play:
  I_M 7, 4.2
  I_L 20.5, 12
  I_L 7, 19.8
  I_Z
  I_FILL
  I_END
s_sym_pencil:
  I_M 15.5, 4.5
  I_L 19.5, 8.5
  I_L 8.5, 19.5
  I_L 4, 20
  I_L 4.5, 15.5
  I_Z
  I_STROKE 2
  I_M 13, 7
  I_L 17, 11
  I_STROKE 2
  I_END
s_sym_clock:
  I_OVAL 3, 3, 18, 18
  I_STROKE 2
  I_M 12, 7
  I_L 12, 12
  I_L 15.5, 14.5
  I_STROKE 2
  I_END
s_sym_back:
  I_M 15, 4.5
  I_L 7.5, 12
  I_L 15, 19.5
  I_STROKE 2.6
  I_END
s_sym_fwd:
  I_M 9, 4.5
  I_L 16.5, 12
  I_L 9, 19.5
  I_STROKE 2.6
  I_END
s_sym_x:
  I_M 6, 6
  I_L 18, 18
  I_M 18, 6
  I_L 6, 18
  I_STROKE 2.4
  I_END
s_sym_tabs:                                 // two windows, one behind
  I_RR 8, 8, 13, 13, 3
  I_STROKE 1.9
  I_M 5.5, 16
  I_L 5, 16
  I_C 3.9, 16, 3, 15.1, 3, 14
  I_L 3, 5
  I_C 3, 3.9, 3.9, 3, 5, 3
  I_L 14, 3
  I_C 15.1, 3, 16, 3.9, 16, 5
  I_L 16, 5.5
  I_STROKE 1.9
  I_END
s_sym_window:
  I_RR 2.5, 4, 19, 16, 3
  I_STROKE 1.9
  I_M 2.5, 9
  I_L 21.5, 9
  I_STROKE 1.9
  I_OVAL 4.8, 5.6, 1.9, 1.9
  I_OVAL 7.6, 5.6, 1.9, 1.9
  I_FILL
  I_END
s_sym_private:                              // glasses
  I_OVAL 2, 10, 8, 8
  I_OVAL 14, 10, 8, 8
  I_STROKE 1.9
  I_M 10, 13.2
  I_C 11, 12.2, 13, 12.2, 14, 13.2
  I_M 2.4, 12.5
  I_L 4.5, 7
  I_M 21.6, 12.5
  I_L 19.5, 7
  I_STROKE 1.9
  I_END
s_sym_tap:                                  // a tap, with its ripple
  I_OVAL 8.5, 8.5, 7, 7
  I_FILL
  I_OVAL 4, 4, 16, 16
  I_STROKE 1.8
  I_END
s_sym_power:
  I_ARC 12, 13, 7.5, -1.05, 4.19
  I_STROKE 2.2
  I_M 12, 3
  I_L 12, 11
  I_STROKE 2.2
  I_END
s_sym_sun:
  I_OVAL 7.5, 7.5, 9, 9
  I_FILL
  I_M 19, 12
  I_L 21.5, 12
  I_M 17, 17
  I_L 18.7, 18.7
  I_M 12, 19
  I_L 12, 21.5
  I_M 7, 17
  I_L 5.3, 18.7
  I_M 5, 12
  I_L 2.5, 12
  I_M 7, 7
  I_L 5.3, 5.3
  I_M 12, 5
  I_L 12, 2.5
  I_M 17, 7
  I_L 18.7, 5.3
  I_STROKE 2
  I_END
s_sym_repeat:                               // a circle going clockwise
  I_ARC 12, 13, 7.5, -1.2, 3.7
  I_STROKE 2.2
  I_M 8.6, 5.3
  I_L 3.6, 6.4
  I_L 8.3, 10.6
  I_Z
  I_FILL
  I_END
s_sym_ok:
  I_OVAL 2, 2, 20, 20
  I_FILL
  I_C2
  I_M 7, 12.5
  I_L 10.5, 16
  I_L 17, 8.5
  I_STROKE 2.4
  I_END
s_sym_err:
  I_OVAL 2, 2, 20, 20
  I_FILL
  I_C2
  I_M 12, 6.5
  I_L 12, 13
  I_STROKE 2.6
  I_OVAL 10.6, 15.6, 2.8, 2.8
  I_FILL
  I_END

.zerofill __DATA,__bss,g_view,8,3
.zerofill __DATA,__bss,g_win,8,3
.zerofill __DATA,__bss,g_cg,8,3
.zerofill __DATA,__bss,g_space,8,3
.zerofill __DATA,__bss,g_shadow_col,8,3
.zerofill __DATA,__bss,g_shadow_acc,8,3
.zerofill __DATA,__bss,g_moments,8,3
.zerofill __DATA,__bss,g_browser,8,3
.zerofill __DATA,__bss,g_mode,8,3
.zerofill __DATA,__bss,g_default_idx,8,3
.zerofill __DATA,__bss,g_screen,8,3
.zerofill __DATA,__bss,g_edit,8,3
.zerofill __DATA,__bss,g_sched_moment,8,3
.zerofill __DATA,__bss,g_sym2,8,3
.zerofill __DATA,__bss,g_toast,8,3
.zerofill __DATA,__bss,g_toast_err,8,3
.zerofill __DATA,__bss,g_fname,8,3
.zerofill __DATA,__bss,g_fadd,8,3
.zerofill __DATA,__bss,g_shot,8,3
.zerofill __DATA,__bss,g_shot_path,8,3
.zerofill __DATA,__bss,g_nhits,8,3
.zerofill __DATA,__bss,g_pending,8,3
.zerofill __DATA,__bss,g_done,8,3
.zerofill __DATA,__bss,g_hits,3072,3
.zerofill __DATA,__bss,g_styles,120,3
.zerofill __DATA,__bss,g_icons,64,3
.zerofill __DATA,__bss,g_time_titles,384,3

.section __TEXT,__cstring,cstring_literals
cs_class_name:     .asciz "MinoraView"
cs_types_action:   .asciz "v@:@"
cs_types_void:     .asciz "v@:"
cs_types_bool0:    .asciz "B@:"
cs_types_bool1:    .asciz "B@:@"
cs_types_rect:     .asciz "v@:{CGRect={CGPoint=dd}{CGSize=dd}}"
cs_block_sig:      .asciz "v24@?0@8@16"
cs_open_flag:      .asciz "--open"
cs_shot_flag:      .asciz "--shot"
cs_hour_env:       .asciz "MINORA_HOUR"
cs_launchctl_path: .asciz "/bin/launchctl"
cs_launchctl_name: .asciz "launchctl"
cs_bootout:        .asciz "bootout"
cs_bootstrap:      .asciz "bootstrap"

NSSTR s_brand,        "Minora"
NSSTR s_feedback,     "Feedback"
NSSTR s_feedback_url, "https://minora.dhananjayan.com/feedback?v=1.1.0&os=mac"
NSSTR s_caption,      "Your day, one tap away."
NSSTR s_g_morning,    "Good morning"
NSSTR s_g_afternoon,  "Good afternoon"
NSSTR s_g_evening,    "Good evening"
NSSTR s_moments,      "Your moments"
NSSTR s_nosites,      "No websites yet"
NSSTR s_onesite,      "1 website"
NSSTR s_fmt_sites,    "%ld websites"
NSSTR s_fmt_more,     "and %ld more"
NSSTR s_empty_moment, "Add the websites you want for this moment."
NSSTR s_add,          "Add"
NSSTR s_add_hint,     "Add a website, like news.com"
NSSTR s_openit,       "Open it for me"
NSSTR s_m_morning,    "Morning"
NSSTR s_m_work,       "Work"
NSSTR s_m_evening,    "Evening"
NSSTR s_u_morning,    "news.google.com\nweather.com\nwikipedia.org"
NSSTR s_u_work,       "mail.google.com\ncalendar.google.com\ndrive.google.com"
NSSTR s_u_evening,    "youtube.com\nopen.spotify.com\nnetflix.com"
NSSTR s_mode_tabs,    "Tabs"
NSSTR s_mode_window,  "Window"
NSSTR s_mode_private, "Private"
NSSTR s_w_tap,        "When I tap"
NSSTR s_w_start,      "When my Mac starts"
NSSTR s_w_15,         "Every 15 minutes"
NSSTR s_w_30,         "Every 30 minutes"
NSSTR s_w_60,         "Every hour"
NSSTR s_fmt_daily_short, "Every day, %@"
NSSTR s_o_tap,        "When I tap play"
NSSTR s_o_start,      "When my Mac starts"
NSSTR s_o_daily,      "Every day at"
NSSTR s_o_15,         "Every 15 minutes"
NSSTR s_o_30,         "Every 30 minutes"
NSSTR s_o_60,         "Every hour"
NSSTR s_fmt_browser,  "Your moments will open in %@."

NSSTR s_empty,        ""
NSSTR s_q,            "?"
NSSTR s_newline,      "\n"
NSSTR s_separators,   " \n\r\t,;"
NSSTR s_hash,         "#"
NSSTR s_www,          "www."
NSSTR s_slash,        "/"
NSSTR s_scheme_sep,   "://"
NSSTR s_https,        "https://"
NSSTR s_probe_url,    "https://example.com"
NSSTR s_absoluteString, "absoluteString"
NSSTR s_open_flag,    "--open"
NSSTR s_fmt_ld,       "%ld"
NSSTR s_key_moments,  "moments"
NSSTR s_key_name,     "name"
NSSTR s_key_urls,     "urls"
NSSTR s_key_when,     "when"
NSSTR s_key_time,     "time"
NSSTR s_key_browser,  "browser"
NSSTR s_key_mode,     "mode"

NSSTR s_st_nothing,   "Add a website to this moment first."
NSSTR s_fmt_tabs1,    "Opened %ld website in %@."
NSSTR s_fmt_tabsN,    "Opened %ld websites in %@."
NSSTR s_fmt_win1,     "Opened %ld website in a new %@ window."
NSSTR s_fmt_winN,     "Opened %ld websites in a new %@ window."
NSSTR s_fmt_priv1,    "Opened %ld website in a private %@ window."
NSSTR s_fmt_privN,    "Opened %ld websites in a private %@ window."
NSSTR s_fmt_fallback, "Opened %ld as tabs (%@ has no new or private windows)."
NSSTR s_fmt_missing,  "Couldn't find %@ on this Mac. Pick another browser."
NSSTR s_fmt_sched_off,   "%@ will open when you tap play."
NSSTR s_fmt_sched_login, "%@ will open each time your Mac starts."
NSSTR s_fmt_sched_15,    "%@ will open every 15 minutes."
NSSTR s_fmt_sched_30,    "%@ will open every 30 minutes."
NSSTR s_fmt_sched_60,    "%@ will open every hour."
NSSTR s_fmt_sched_daily, "%@ will open every day at %@."
NSSTR s_st_sched_fail,   "Couldn't set that up. Please try again."

NSSTR s_fmt_label,    "io.github.cs21b043.minora.%ld"
NSSTR s_fmt_agent_path, "%@/Library/LaunchAgents/%@.plist"
NSSTR s_fmt_gui,      "gui/%u"
NSSTR s_fmt_gui_label, "gui/%u/%@"
NSSTR s_old_agent_path, "Library/LaunchAgents/io.github.cs21b043.opentabs.plist"
NSSTR s_fmt_old_label, "gui/%u/io.github.cs21b043.opentabs"
NSSTR s_key_Label,    "Label"
NSSTR s_key_ProgramArguments, "ProgramArguments"
NSSTR s_key_RunAtLoad, "RunAtLoad"
NSSTR s_key_StartInterval, "StartInterval"
NSSTR s_key_StartCalendarInterval, "StartCalendarInterval"
NSSTR s_key_Hour,     "Hour"
NSSTR s_key_Minute,   "Minute"
NSSTR s_key_EnvironmentVariables, "EnvironmentVariables"
NSSTR s_key_MallocNanoZone, "MallocNanoZone"
NSSTR s_zero,         "0"

NSSTR s_close,        "Close Window"
NSSTR s_quit,         "Quit Minora"
NSSTR s_edit,         "Edit"
NSSTR s_undo,         "Undo"
NSSTR s_redo,         "Redo"
NSSTR s_cut,          "Cut"
NSSTR s_copy,         "Copy"
NSSTR s_paste,        "Paste"
NSSTR s_selall,       "Select All"
NSSTR s_key_q,        "q"
NSSTR s_key_w,        "w"
NSSTR s_key_z,        "z"
NSSTR s_key_Z,        "Z"
NSSTR s_key_x,        "x"
NSSTR s_key_c,        "c"
NSSTR s_key_v,        "v"
NSSTR s_key_a,        "a"

NSSTR s_bn_default,   "Default browser"
NSSTR s_bn_safari,    "Safari"
NSSTR s_bn_chrome,    "Google Chrome"
NSSTR s_bn_firefox,   "Mozilla Firefox"
NSSTR s_bn_edge,      "Microsoft Edge"
NSSTR s_bn_brave,     "Brave"
NSSTR s_bn_opera,     "Opera"
NSSTR s_bn_vivaldi,   "Vivaldi"
NSSTR s_bs_default,   "your default browser"
NSSTR s_bs_chrome,    "Chrome"
NSSTR s_bs_firefox,   "Firefox"
NSSTR s_bs_edge,      "Edge"
NSSTR s_bid_safari,   "com.apple.Safari"
NSSTR s_bid_chrome,   "com.google.Chrome"
NSSTR s_bid_firefox,  "org.mozilla.firefox"
NSSTR s_bid_edge,     "com.microsoft.edgemac"
NSSTR s_bid_brave,    "com.brave.Browser"
NSSTR s_bid_opera,    "com.operasoftware.Opera"
NSSTR s_bid_vivaldi,  "com.vivaldi.Vivaldi"
NSSTR s_f_newwin2,    "--new-window"
NSSTR s_f_newwin1,    "-new-window"
NSSTR s_f_incog,      "--incognito"
NSSTR s_f_inpriv,     "--inprivate"
NSSTR s_f_private,    "--private"
NSSTR s_f_ffpriv,     "-private-window"

CLS NSApplication
CLS NSObject
CLS NSView
CLS NSMenu
CLS NSMenuItem
CLS NSWindow
CLS NSAppearance
CLS NSTextField
CLS NSFont
CLS NSColor
CLS NSColorSpace
CLS NSCursor
CLS NSGraphicsContext
CLS NSUserDefaults
CLS NSCharacterSet
CLS NSMutableArray
CLS NSMutableDictionary
CLS NSDictionary
CLS NSURL
CLS NSWorkspace
CLS NSWorkspaceOpenConfiguration
CLS NSString
CLS NSBundle
CLS NSDate
CLS NSCalendar
CLS NSDateFormatter
CLS NSNumber
CLS NSFileManager

SEL sharedApplication,     "sharedApplication"
SEL setActivationPolicy,   "setActivationPolicy:"
SEL setDelegate,           "setDelegate:"
SEL alloc,                 "alloc"
SEL new,                   "new"
SEL initWithTitle,         "initWithTitle:"
SEL initWithFrame,         "initWithFrame:"
SEL addItem,               "addItem:"
SEL addItemWithTitle,      "addItemWithTitle:action:keyEquivalent:"
SEL setSubmenu,            "setSubmenu:"
SEL setMainMenu,           "setMainMenu:"
SEL terminate,             "terminate:"
SEL performClose,          "performClose:"
SEL undo,                  "undo:"
SEL redo,                  "redo:"
SEL cut,                   "cut:"
SEL copy_,                 "copy:"
SEL paste,                 "paste:"
SEL selectAll,             "selectAll:"
SEL initWithContentRect,   "initWithContentRect:styleMask:backing:defer:"
SEL setTitle,              "setTitle:"
SEL setTitlebarAppearsTransparent, "setTitlebarAppearsTransparent:"
SEL setTitleVisibility,    "setTitleVisibility:"
SEL setReleasedWhenClosed, "setReleasedWhenClosed:"
SEL appearanceNamed,       "appearanceNamed:"
SEL sRGBColorSpace,        "sRGBColorSpace"
SEL setColorSpace,         "setColorSpace:"
SEL setAppearance,         "setAppearance:"
SEL setContentView,        "setContentView:"
SEL center,                "center"
SEL makeKeyAndOrderFront,  "makeKeyAndOrderFront:"
SEL makeFirstResponder,    "makeFirstResponder:"
SEL activateIgnoringOtherApps, "activateIgnoringOtherApps:"
SEL run,                   "run"
SEL currentContext,        "currentContext"
SEL CGContext,             "CGContext"
SEL invalidateCursorRectsForView, "invalidateCursorRectsForView:"
SEL setNeedsDisplay,       "setNeedsDisplay:"
SEL locationInWindow,      "locationInWindow"
SEL convertPoint,          "convertPoint:fromView:"
SEL performWindowDragWithEvent, "performWindowDragWithEvent:"
SEL keyCode,               "keyCode"
SEL pointingHandCursor,    "pointingHandCursor"
SEL addCursorRect,         "addCursorRect:cursor:"
SEL drawAtPoint,           "drawAtPoint:withAttributes:"
SEL sizeWithAttributes,    "sizeWithAttributes:"
SEL drawInRect,            "drawInRect:"
SEL colorWithSRGBRed,      "colorWithSRGBRed:green:blue:alpha:"
SEL systemFontOfSize_weight, "systemFontOfSize:weight:"
SEL fontDescriptor,        "fontDescriptor"
SEL fontDescriptorWithDesign, "fontDescriptorWithDesign:"
SEL fontWithDescriptor_size, "fontWithDescriptor:size:"
SEL dictionaryWithObjects, "dictionaryWithObjects:forKeys:count:"
SEL currentCalendar,       "currentCalendar"
SEL date,                  "date"
SEL component,             "component:fromDate:"
SEL dateBySettingHour,     "dateBySettingHour:minute:second:ofDate:options:"
SEL localizedStringFromDate, "localizedStringFromDate:dateStyle:timeStyle:"
SEL standardUserDefaults,  "standardUserDefaults"
SEL arrayForKey,           "arrayForKey:"
SEL objectForKey,          "objectForKey:"
SEL integerForKey,         "integerForKey:"
SEL integerValue,          "integerValue"
SEL setObject,             "setObject:forKey:"
SEL setInteger,            "setInteger:forKey:"
SEL objectAtIndex,         "objectAtIndex:"
SEL count,                 "count"
SEL mutableCopy,           "mutableCopy"
SEL copy,                  "copy"
SEL release,               "release"
SEL retain,                "retain"
SEL autorelease,           "autorelease"
SEL addObject,             "addObject:"
SEL removeObjectAtIndex,   "removeObjectAtIndex:"
SEL componentsJoinedByString, "componentsJoinedByString:"
SEL appendString,          "appendString:"
SEL length,                "length"
SEL characterAtIndex,      "characterAtIndex:"
SEL substringToIndex,      "substringToIndex:"
SEL substringFromIndex,    "substringFromIndex:"
SEL uppercaseString,       "uppercaseString"
SEL hasPrefix,             "hasPrefix:"
SEL rangeOfString,         "rangeOfString:"
SEL rangeOfCharacterFromSet, "rangeOfCharacterFromSet:"
SEL stringByTrimmingCharactersInSet, "stringByTrimmingCharactersInSet:"
SEL componentsSeparatedByCharactersInSet, "componentsSeparatedByCharactersInSet:"
SEL newlineCharacterSet,   "newlineCharacterSet"
SEL whitespaceCharacterSet, "whitespaceCharacterSet"
SEL whitespaceAndNewlineCharacterSet, "whitespaceAndNewlineCharacterSet"
SEL alphanumericCharacterSet, "alphanumericCharacterSet"
SEL invertedSet,           "invertedSet"
SEL characterSetWithCharactersInString, "characterSetWithCharactersInString:"
SEL array,                 "array"
SEL arrayWithArray,        "arrayWithArray:"
SEL dictionary,            "dictionary"
SEL dictionaryWithObject,  "dictionaryWithObject:forKey:"
SEL numberWithBool,        "numberWithBool:"
SEL numberWithInteger,     "numberWithInteger:"
SEL stringWithFormat,      "stringWithFormat:"
SEL stringWithUTF8String,  "stringWithUTF8String:"
SEL stringByAppendingString, "stringByAppendingString:"
SEL stringByAppendingPathComponent, "stringByAppendingPathComponent:"
SEL stringByDeletingLastPathComponent, "stringByDeletingLastPathComponent"
SEL UTF8String,            "UTF8String"
SEL URLWithString,         "URLWithString:"
SEL sharedWorkspace,       "sharedWorkspace"
SEL openURL,               "openURL:"
SEL URLForApplicationToOpenURL, "URLForApplicationToOpenURL:"
SEL URLForApplicationWithBundleIdentifier, "URLForApplicationWithBundleIdentifier:"
SEL bundleWithURL,         "bundleWithURL:"
SEL bundleIdentifier,      "bundleIdentifier"
SEL mainBundle,            "mainBundle"
SEL executablePath,        "executablePath"
SEL path,                  "path"
SEL iconForFile,           "iconForFile:"
SEL configuration,         "configuration"
SEL setArguments,          "setArguments:"
SEL setCreatesNewApplicationInstance, "setCreatesNewApplicationInstance:"
SEL openURLs,              "openURLs:withApplicationAtURL:configuration:completionHandler:"
SEL openApplicationAtURL,  "openApplicationAtURL:configuration:completionHandler:"
SEL valueForKey,           "valueForKey:"
SEL subarrayWithRange,     "subarrayWithRange:"
SEL addObjectsFromArray,   "addObjectsFromArray:"
SEL isEqualToString,       "isEqualToString:"
SEL writeToFile,           "writeToFile:atomically:"
SEL defaultManager,        "defaultManager"
SEL removeItemAtPath,      "removeItemAtPath:error:"
SEL createDirectoryAtPath, "createDirectoryAtPath:withIntermediateDirectories:attributes:error:"
SEL fileExistsAtPath,      "fileExistsAtPath:"
SEL cancelPreviousPerformRequestsWithTarget, "cancelPreviousPerformRequestsWithTarget:selector:object:"
SEL performSelector,       "performSelector:withObject:afterDelay:"
SEL stringValue,           "stringValue"
SEL setStringValue,        "setStringValue:"
SEL setHidden,             "setHidden:"
SEL setBezeled,            "setBezeled:"
SEL setBordered,           "setBordered:"
SEL setDrawsBackground,    "setDrawsBackground:"
SEL setFocusRingType,      "setFocusRingType:"
SEL setUsesSingleLineMode, "setUsesSingleLineMode:"
SEL cell,                  "cell"
SEL setScrollable,         "setScrollable:"
SEL setFont,               "setFont:"
SEL setTarget,             "setTarget:"
SEL setAction,             "setAction:"
SEL setPlaceholderString,  "setPlaceholderString:"
SEL addSubview,            "addSubview:"
SEL bounds,                "bounds"
SEL bitmapImageRepForCachingDisplayInRect, "bitmapImageRepForCachingDisplayInRect:"
SEL cacheDisplayInRect,    "cacheDisplayInRect:toBitmapImageRep:"
SEL representationUsingType, "representationUsingType:properties:"
SEL drawRect,              "drawRect:"
SEL isFlipped,             "isFlipped"
SEL acceptsFirstResponder, "acceptsFirstResponder"
SEL acceptsFirstMouse,     "acceptsFirstMouse:"
SEL mouseDown,             "mouseDown:"
SEL keyDown,               "keyDown:"
SEL resetCursorRects,      "resetCursorRects"
SEL hideToast,             "hideToast:"
SEL relieve,               "relieve:"
SEL applySchedule,         "applySchedule:"
SEL nameChanged,           "nameChanged:"
SEL addSite,               "addSite:"
SEL shouldTerminateAfterLastWindowClosed, "applicationShouldTerminateAfterLastWindowClosed:"
SEL willTerminate,         "applicationWillTerminate:"

.section __DATA,__objc_imageinfo,regular,no_dead_strip
L_OBJC_IMAGE_INFO: .long 0, 64
