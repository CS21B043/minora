// =============================================================================
//  Open Multiple Tabs for macOS
//
//  Pure ARM64 assembly. No Objective-C or Swift source: the UI is AppKit,
//  driven directly through the Objective-C runtime (objc_msgSend).
//  Selector, class and NSString references are emitted into the same Mach-O
//  sections clang uses (__objc_selrefs, __objc_classrefs, __cfstring), so dyld
//  resolves them at load time and the app makes no lookups at runtime.
//
//  Two ways to run:
//    OpenTabs            the window
//    OpenTabs --open     no window: open the saved websites and exit
//                        (what the login / timed schedule runs, via launchd,
//                        so nothing stays in memory between runs)
//
//  Build:  macos/build.sh   (Xcode command line tools; clang is only the
//                            assembler + linker driver here)
//
//  AAPCS64 / Apple notes:
//    args in x0-x7 (floating point / NSRect in d0-d7), result in x0 (or d0).
//    x19-x28, x29 (fp), d8-d15 are callee-saved; sp stays 16-byte aligned.
//    variadic arguments (stringWithFormat:) go on the stack, not registers.
//    objc_msgSend(receiver = x0, selector = x1, args...) like a C call.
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

.macro RECT x, y, w, h                      // NSRect in d0-d3 (points)
  mov   w9, #\x
  scvtf d0, w9
  mov   w9, #\y
  scvtf d1, w9
  mov   w9, #\w
  scvtf d2, w9
  mov   w9, #\h
  scvtf d3, w9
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

// autoresizing masks (Cocoa's origin is bottom-left)
.set MIN_X,    1        // stick to the right edge
.set WIDTH,    2
.set MAX_Y,    8        // stick to the bottom edge
.set HEIGHT,  16
.set MIN_Y,   32        // stick to the top edge

// browser table entry: title, bundle id, short name, new-window flag,
// private flag, style (0 = flag + all URLs, 1 = Firefox: flag + one URL)
.set NBROWSERS, 8
.set BROWSER_SIZE, 48
.set B_ID, 8
.set B_SHORT, 16
.set B_NEWWIN, 24
.set B_PRIVATE, 32
.set B_STYLE, 40

// "Open automatically" choices
.set WHEN_NEVER, 0
.set WHEN_LOGIN, 1
.set WHEN_DAILY, 5
.set NWHEN, 6

// ---------------------------------------------------------------------------
.text
.globl _main
.p2align 2
_main:
  PROLOGUE
  mov   x19, x0                             // argc
  mov   x20, x1                             // argv
  bl    _objc_autoreleasePoolPush

  cmp   x19, #2                             // "OpenTabs --open": no window
  b.lo  0f
  ldr   x0, [x20, #8]
  ADR   x1, cs_open_flag
  bl    _strcmp
  cbz   w0, _headless
0:
  LDCLS x0, NSApplication
  SEND  sharedApplication
  mov   x19, x0                             // x19 = NSApp
  mov   x2, #0                              // NSApplicationActivationPolicyRegular
  SEND  setActivationPolicy

  // --- a tiny controller class, built at runtime: button targets + delegate
  LDCLS x0, NSObject
  ADR   x1, cs_class_name
  mov   x2, #0
  bl    _objc_allocateClassPair
  mov   x20, x0
  ADR   x21, method_table
  mov   x22, #6
1:
  mov   x0, x20
  ldr   x1, [x21]
  ldr   x1, [x1]                            // selector
  ldr   x2, [x21, #8]                       // implementation
  ldr   x3, [x21, #16]                      // type encoding
  bl    _class_addMethod
  add   x21, x21, #24
  subs  x22, x22, #1
  b.ne  1b
  mov   x0, x20
  bl    _objc_registerClassPair
  mov   x0, x20
  SEND  new
  mov   x20, x0                             // x20 = controller
  STG   x20, g_ctrl, x9
  mov   x0, x19
  mov   x2, x20
  SEND  setDelegate

  // --- menu bar: app menu (Quit) and Edit menu (so Cmd+V/C/X/A/Z work)
  LDCLS x0, NSMenu
  SEND  new
  mov   x21, x0                             // menu bar
  LDCLS x0, NSMenuItem
  SEND  new
  mov   x22, x0
  mov   x0, x21
  mov   x2, x22
  SEND  addItem
  LDCLS x0, NSMenu
  SEND  new
  mov   x23, x0
  ADR   x2, s_quit
  LDSEL x3, terminate
  ADR   x4, s_key_q
  SEND  addItemWithTitle
  mov   x0, x22
  mov   x2, x23
  SEND  setSubmenu

  LDCLS x0, NSMenuItem
  SEND  new
  mov   x22, x0
  mov   x0, x21
  mov   x2, x22
  SEND  addItem
  LDCLS x0, NSMenu
  SEND  alloc
  ADR   x2, s_edit
  SEND  initWithTitle
  mov   x23, x0
  ADR   x24, edit_items
  mov   x25, #6
2:
  mov   x0, x23
  ldr   x2, [x24]                           // title
  ldr   x3, [x24, #8]
  ldr   x3, [x3]                            // action
  ldr   x4, [x24, #16]                      // key
  SEND  addItemWithTitle
  add   x24, x24, #24
  subs  x25, x25, #1
  b.ne  2b
  mov   x0, x22
  mov   x2, x23
  SEND  setSubmenu
  mov   x0, x19
  mov   x2, x21
  SEND  setMainMenu

  // --- the window
  LDCLS x0, NSWindow
  SEND  alloc
  RECT  0, 0, 620, 520
  mov   x2, #15                             // titled|closable|miniaturizable|resizable
  mov   x3, #2                              // NSBackingStoreBuffered
  mov   x4, #0
  SEND  initWithContentRect
  mov   x21, x0                             // x21 = window
  ADR   x2, s_title
  SEND  setTitle
  mov   x0, x21
  mov   w9, #600
  scvtf d0, w9
  mov   w9, #400
  scvtf d1, w9
  SEND  setContentMinSize
  mov   x0, x21
  mov   x2, #0
  SEND  setReleasedWhenClosed
  mov   x0, x21
  SEND  center
  mov   x0, x21
  SEND  contentView
  STG   x0, g_content, x9

  //   Websites to open, one per line:
  //   [list ..........................................................]
  //   Browser:            [Default browser   v]  Open as: [New tabs  v]
  //   Open automatically: [Every day at      v] [ 9:00 AM ]
  //   status ...................          [Load from file...] [Open now]
  ADR   x0, s_hint
  RECT  12, 494, 596, 16
  mov   x2, #(WIDTH | MIN_Y)
  bl    _label

  LDCLS x0, NSTextView
  SEND  scrollableTextView
  mov   x22, x0
  mov   x2, #2                              // NSBezelBorder
  SEND  setBorderType
  mov   x0, x22
  RECT  12, 126, 596, 362
  mov   x2, #(WIDTH | HEIGHT)
  bl    _place
  SEND  documentView
  mov   x22, x0                             // x22 = text view
  STG   x22, g_tv, x9
  ADR   x23, textview_off                   // plain text, no "smart" edits
  mov   x24, #6
3:
  mov   x0, x22
  ldr   x1, [x23], #8
  ldr   x1, [x1]
  mov   x2, #0
  bl    _objc_msgSend
  subs  x24, x24, #1
  b.ne  3b
  mov   x0, x22
  mov   x2, #1
  SEND  setAllowsUndo
  LDCLS x0, NSFont
  fmov  d0, #13.0
  SEND  systemFontOfSize
  mov   x2, x0
  mov   x0, x22
  SEND  setFont
  mov   x0, x22
  fmov  d0, #5.0
  fmov  d1, #5.0
  SEND  setTextContainerInset

  ADR   x0, s_browser
  RECT  12, 94, 130, 17
  mov   x2, #MAX_Y
  bl    _label
  ADR   x0, browsers
  mov   x1, #NBROWSERS
  mov   x2, #BROWSER_SIZE
  RECT  144, 89, 196, 26
  bl    _popup
  STG   x0, g_pop_browser, x9

  ADR   x0, s_open_as
  RECT  352, 94, 60, 17
  mov   x2, #MAX_Y
  bl    _label
  ADR   x0, modes
  mov   x1, #3
  mov   x2, #8
  RECT  412, 89, 170, 26
  bl    _popup
  STG   x0, g_pop_mode, x9

  ADR   x0, s_open_auto
  RECT  12, 60, 130, 17
  mov   x2, #MAX_Y
  bl    _label
  ADR   x0, whens
  mov   x1, #NWHEN
  mov   x2, #8
  RECT  144, 55, 196, 26
  bl    _popup
  STG   x0, g_pop_when, x9

  LDCLS x0, NSDatePicker
  SEND  new
  mov   x23, x0
  STG   x23, g_picker, x9
  mov   x2, #0                              // text field + stepper
  SEND  setDatePickerStyle
  mov   x0, x23
  mov   x2, #0x0c                           // hours and minutes only
  SEND  setDatePickerElements
  mov   x0, x23
  mov   x2, x20
  SEND  setTarget
  mov   x0, x23
  LDSEL x2, settingsChanged
  SEND  setAction
  mov   x0, x23
  RECT  350, 56, 110, 24
  mov   x2, #MAX_Y
  bl    _place

  LDCLS x0, NSButton
  ADR   x2, s_load
  mov   x3, x20
  LDSEL x4, loadList
  SEND  buttonWithTitle
  RECT  362, 12, 136, 32
  mov   x2, #(MIN_X | MAX_Y)
  bl    _place

  LDCLS x0, NSButton
  ADR   x2, s_open
  mov   x3, x20
  LDSEL x4, openAll
  SEND  buttonWithTitle
  mov   x23, x0
  ADR   x2, s_return                        // Cmd+Return = Open now
  SEND  setKeyEquivalent
  mov   x0, x23
  mov   x2, #0x100000                       // NSEventModifierFlagCommand
  SEND  setKeyEquivalentModifierMask
  mov   x0, x23
  RECT  498, 12, 112, 32
  mov   x2, #(MIN_X | MAX_Y)
  bl    _place

  ADR   x0, s_empty
  RECT  12, 21, 344, 16
  mov   x2, #(WIDTH | MAX_Y)
  bl    _label
  STG   x0, g_status, x9
  mov   x2, #4                              // truncate with "..." if long
  SEND  setLineBreakMode

  // --- restore the last list and settings
  LDCLS x0, NSUserDefaults
  SEND  standardUserDefaults
  mov   x23, x0
  ADR   x2, s_key_urls
  SEND  stringForKey
  ADR   x24, s_st_back
  cbnz  x0, 4f
  ADR   x0, s_sample                        // first run: a short example
  ADR   x24, s_st_welcome
4:
  mov   x2, x0
  mov   x0, x22
  SEND  setString
  mov   x0, x24
  mov   w1, #0
  bl    _set_status

  ADR   x24, restore_table                  // key -> popup, clamp
  mov   x25, #3
5:
  mov   x0, x23
  ldr   x2, [x24]
  SEND  integerForKey
  ldr   x9, [x24, #16]
  cmp   x0, x9
  csel  x2, x0, xzr, lo
  ldr   x0, [x24, #8]
  ldr   x0, [x0]
  SEND  selectItemAtIndex
  add   x24, x24, #24
  subs  x25, x25, #1
  b.ne  5b

  mov   x0, x23                             // time of day (minutes), 9:00 by default
  ADR   x2, s_key_time
  SEND  objectForKey
  mov   x24, #540
  cbz   x0, 6f
  SEND  integerValue
  mov   x24, x0
6:
  mov   x0, x24
  bl    _set_picker_minutes
  bl    _sync_picker

  mov   x0, x21
  mov   x2, #0
  SEND  makeKeyAndOrderFront
  mov   x0, x21
  mov   x2, x22
  SEND  makeFirstResponder
  mov   x0, x19
  mov   x2, #1
  SEND  activateIgnoringOtherApps
  mov   x0, x19
  SEND  run                                 // returns only at exit
  mov   w0, #0
  EPILOGUE

// ---------------------------------------------------------------------------
// _headless: "--open". Read the saved list, open it, exit once the system
// has handed the URLs to the browser. No NSApplication, no window.
// ---------------------------------------------------------------------------
.p2align 2
_headless:
  mov   w0, #20                             // safety net: never linger
  bl    _alarm
  LDCLS x0, NSUserDefaults
  SEND  standardUserDefaults
  mov   x19, x0
  ADR   x2, s_key_urls
  SEND  stringForKey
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
// over and the headless run is finished issuing them, exit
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
// _open_list(x0 = text, x1 = browser index, x2 = mode 0 tabs/1 window/2 private)
//   -> x0 = status NSString, w1 = 1 if it's an error
//
//   split into lines, trim, skip blanks and # notes, add https:// where
//   there's no scheme, then hand the URLs to the browser in one go, so they
//   open as tabs of one window.
// ---------------------------------------------------------------------------
.p2align 2
_open_list:
  PROLOGUE
  mov   x27, x1
  cmp   x2, #3                              // mode: 0..2
  csel  x28, x2, xzr, lo
  mov   x19, x0
  LDCLS x0, NSCharacterSet
  SEND  newlineCharacterSet
  mov   x2, x0
  mov   x0, x19
  SEND  componentsSeparatedByCharactersInSet
  mov   x19, x0                             // x19 = lines
  LDCLS x0, NSCharacterSet
  SEND  whitespaceCharacterSet
  mov   x20, x0                             // x20 = blanks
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
  mov   x2, x20
  SEND  stringByTrimmingCharactersInSet
  mov   x24, x0
  SEND  length
  cbz   x0, Lol_next
  mov   x0, x24
  ADR   x2, s_hash
  SEND  hasPrefix
  tst   w0, #0xff                           // BOOL: only the low byte counts
  b.ne  Lol_next
  mov   x0, x24                             // scheme = letters/digits then "://"
  ADR   x2, s_scheme_sep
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
// _apply_schedule(x0 = when, x1 = minutes after midnight)
//   -> x0 = status NSString, w1 = 1 if it's an error
//   A LaunchAgent runs "OpenTabs --open" at login / every N min / daily.
// ---------------------------------------------------------------------------
.p2align 2
_apply_schedule:
  PROLOGUE
  mov   x19, x0
  mov   x20, x1
  bl    _NSHomeDirectory
  ADR   x2, s_agent_path
  SEND  stringByAppendingPathComponent
  mov   x21, x0                             // x21 = plist path

  bl    _getuid                             // stop the current schedule
  mov   x1, x0
  ADR   x0, s_fmt_gui_label
  bl    _format2
  SEND  UTF8String
  mov   x1, x0
  ADR   x0, cs_bootout
  mov   x2, #0
  bl    _launchctl

  cbnz  x19, 1f
  LDCLS x0, NSFileManager                   // "Only when I click": remove it
  SEND  defaultManager
  mov   x2, x21
  mov   x3, #0
  SEND  removeItemAtPath
  ADR   x0, s_st_sched_off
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
  ADR   x2, s_agent_label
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
  mov   x0, x22
  mov   x2, x23
  ADR   x3, s_key_ProgramArguments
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
  ADR   x24, s_st_sched_login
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
  ADR   x9, sched_messages
  sub   x10, x19, #2
  ldr   x24, [x9, x10, lsl #3]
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
  LDG   x0, g_picker
  SEND  dateValue
  mov   x2, x0
  LDCLS x0, NSDateFormatter
  mov   x3, #0                              // no date
  mov   x4, #1                              // short time, user's locale
  SEND  localizedStringFromDate
  mov   x1, x0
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
  EPILOGUE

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

// ---------------------------------------------------------------------------
// UI helpers
// ---------------------------------------------------------------------------

// _place(x0 = view, x2 = autoresizing mask, d0-d3 = frame) -> x0 = view
.p2align 2
_place:
  stp   x29, x30, [sp, #-32]!
  mov   x29, sp
  stp   x19, x20, [sp, #16]
  mov   x19, x0
  mov   x20, x2
  SEND  setFrame
  mov   x0, x19
  mov   x2, x20
  SEND  setAutoresizingMask
  LDG   x0, g_content
  mov   x2, x19
  SEND  addSubview
  mov   x0, x19
  ldp   x19, x20, [sp, #16]
  ldp   x29, x30, [sp], #32
  ret

// _label(x0 = text, x2 = mask, d0-d3 = frame) -> x0 = label
.p2align 2
_label:
  stp   x29, x30, [sp, #-64]!
  mov   x29, sp
  stp   x19, x20, [sp, #16]
  stp   d8, d9, [sp, #32]
  stp   d10, d11, [sp, #48]
  fmov  d8, d0
  fmov  d9, d1
  fmov  d10, d2
  fmov  d11, d3
  mov   x19, x2
  mov   x2, x0
  LDCLS x0, NSTextField
  SEND  labelWithString
  fmov  d0, d8
  fmov  d1, d9
  fmov  d2, d10
  fmov  d3, d11
  mov   x2, x19
  bl    _place
  ldp   d10, d11, [sp, #48]
  ldp   d8, d9, [sp, #32]
  ldp   x19, x20, [sp, #16]
  ldp   x29, x30, [sp], #64
  ret

// _popup(x0 = items, x1 = count, x2 = stride, d0-d3 = frame) -> x0 = popup
//   items[i] is an NSString*; changes call the controller's settingsChanged:
.p2align 2
_popup:
  PROLOGUE
  stp   d8, d9, [sp, #-32]!
  stp   d10, d11, [sp, #16]
  fmov  d8, d0
  fmov  d9, d1
  fmov  d10, d2
  fmov  d11, d3
  mov   x19, x0
  mov   x20, x1
  mov   x21, x2
  LDCLS x0, NSPopUpButton
  SEND  alloc
  fmov  d0, d8
  fmov  d1, d9
  fmov  d2, d10
  fmov  d3, d11
  mov   x2, #0
  SEND  initWithFrame
  mov   x22, x0
1:
  mov   x0, x22
  ldr   x2, [x19]
  SEND  addItemWithTitle_
  add   x19, x19, x21
  subs  x20, x20, #1
  b.ne  1b
  mov   x0, x22
  LDG   x2, g_ctrl
  SEND  setTarget
  mov   x0, x22
  LDSEL x2, settingsChanged
  SEND  setAction
  mov   x0, x22
  fmov  d0, d8
  fmov  d1, d9
  fmov  d2, d10
  fmov  d3, d11
  mov   x2, #MAX_Y
  bl    _place
  ldp   d10, d11, [sp, #16]
  ldp   d8, d9, [sp], #32
  EPILOGUE

// _set_status(x0 = NSString, w1 = 1 for an error)
.p2align 2
_set_status:
  stp   x29, x30, [sp, #-32]!
  mov   x29, sp
  stp   x19, x20, [sp, #16]
  mov   w19, w1
  mov   x2, x0
  LDG   x0, g_status
  SEND  setStringValue
  LDCLS x0, NSColor
  cbz   w19, 1f
  SEND  systemRedColor
  b     2f
1:
  SEND  secondaryLabelColor
2:
  mov   x2, x0
  LDG   x0, g_status
  SEND  setTextColor
  ldp   x19, x20, [sp, #16]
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

// _picker_minutes() -> x0 = picker time as minutes after midnight
.p2align 2
_picker_minutes:
  stp   x29, x30, [sp, #-48]!
  mov   x29, sp
  stp   x19, x20, [sp, #16]
  str   x21, [sp, #32]
  LDG   x0, g_picker
  SEND  dateValue
  mov   x19, x0
  LDCLS x0, NSCalendar
  SEND  currentCalendar
  mov   x20, x0
  mov   x2, #32                             // NSCalendarUnitHour
  mov   x3, x19
  SEND  component
  mov   x21, x0
  mov   x0, x20
  mov   x2, #64                             // NSCalendarUnitMinute
  mov   x3, x19
  SEND  component
  mov   x9, #60
  madd  x0, x21, x9, x0
  ldr   x21, [sp, #32]
  ldp   x19, x20, [sp, #16]
  ldp   x29, x30, [sp], #48
  ret

// _set_picker_minutes(x0 = minutes after midnight)
.p2align 2
_set_picker_minutes:
  stp   x29, x30, [sp, #-32]!
  mov   x29, sp
  stp   x19, x20, [sp, #16]
  mov   x19, x0
  LDCLS x0, NSCalendar
  SEND  currentCalendar
  mov   x9, #60
  udiv  x2, x19, x9                         // hour
  msub  x3, x2, x9, x19                     // minute
  bl    _calendar_set
  mov   x2, x0
  LDG   x0, g_picker
  SEND  setDateValue
  ldp   x19, x20, [sp, #16]
  ldp   x29, x30, [sp], #32
  ret

// _calendar_set(x0 = calendar, x2 = hour, x3 = minute) -> today at that time
.p2align 2
_calendar_set:
  stp   x29, x30, [sp, #-48]!
  mov   x29, sp
  stp   x19, x20, [sp, #16]
  stp   x21, x22, [sp, #32]
  mov   x19, x0
  mov   x20, x2
  mov   x21, x3
  LDCLS x0, NSDate
  SEND  date
  mov   x5, x0
  mov   x0, x19
  mov   x2, x20
  mov   x3, x21
  mov   x4, #0
  mov   x6, #0
  SEND  dateBySettingHour
  ldp   x21, x22, [sp, #32]
  ldp   x19, x20, [sp, #16]
  ldp   x29, x30, [sp], #48
  ret

// _sync_picker: the time box only shows for "Every day at"
.p2align 2
_sync_picker:
  stp   x29, x30, [sp, #-16]!
  mov   x29, sp
  LDG   x0, g_pop_when
  SEND  indexOfSelectedItem
  cmp   x0, #WHEN_DAILY
  cset  x2, ne
  LDG   x0, g_picker
  SEND  setHidden
  ldp   x29, x30, [sp], #16
  ret

// _save_state: remember the list and the settings (NSUserDefaults)
.p2align 2
_save_state:
  PROLOGUE
  LDCLS x0, NSUserDefaults
  SEND  standardUserDefaults
  mov   x19, x0
  LDG   x0, g_tv
  SEND  string
  SEND  copy                                // the view's string is live; snapshot it
  SEND  autorelease
  mov   x2, x0
  mov   x0, x19
  ADR   x3, s_key_urls
  SEND  setObject
  ADR   x20, restore_table
  mov   x21, #3
1:
  ldr   x0, [x20, #8]
  ldr   x0, [x0]
  SEND  indexOfSelectedItem
  mov   x2, x0
  mov   x0, x19
  ldr   x3, [x20]
  SEND  setInteger
  add   x20, x20, #24
  subs  x21, x21, #1
  b.ne  1b
  bl    _picker_minutes
  mov   x2, x0
  mov   x0, x19
  ADR   x3, s_key_time
  SEND  setInteger
  EPILOGUE

// ---------------------------------------------------------------------------
// Controller methods: (x0 = self, x1 = _cmd, x2 = sender)
// ---------------------------------------------------------------------------
.p2align 2
_ot_should_terminate:                       // last window closed -> quit
  mov   w0, #1
  ret

.p2align 2
_ot_will_terminate:
  b     _save_state

// -- Open now ----------------------------------------------------------------
.p2align 2
_ot_open_all:
  PROLOGUE
  LDG   x0, g_pop_browser
  SEND  indexOfSelectedItem
  mov   x19, x0
  LDG   x0, g_pop_mode
  SEND  indexOfSelectedItem
  mov   x20, x0
  LDG   x0, g_tv
  SEND  string
  mov   x1, x19
  mov   x2, x20
  bl    _open_list
  mov   w19, w1
  bl    _set_status
  cbnz  w19, 1f
  bl    _save_state
1:
  EPILOGUE

// -- any dropdown or the time changed ----------------------------------------
.p2align 2
_ot_settings_changed:
  PROLOGUE
  mov   x19, x0
  mov   x20, x2
  bl    _save_state
  LDG   x9, g_pop_when
  LDG   x10, g_picker
  cmp   x20, x9
  ccmp  x20, x10, #4, ne                    // sender is "when" or the time?
  b.ne  1f
  bl    _sync_picker
  LDCLS x0, NSObject                        // apply after 0.6 s of quiet
  mov   x2, x19
  LDSEL x3, applySchedule
  mov   x4, #0
  SEND  cancelPreviousPerformRequestsWithTarget
  mov   x0, x19
  LDSEL x2, applySchedule
  mov   x3, #0
  ldr   d0, Lsixtenths
  SEND  performSelector
1:
  EPILOGUE
Lsixtenths: .double 0.6

.p2align 2
_ot_apply_schedule:
  PROLOGUE
  LDG   x0, g_pop_when
  SEND  indexOfSelectedItem
  mov   x19, x0
  bl    _picker_minutes
  mov   x1, x0
  mov   x0, x19
  bl    _apply_schedule
  bl    _set_status
  EPILOGUE

// -- Load from file... -------------------------------------------------------
.p2align 2
_ot_load_list:
  PROLOGUE
  LDCLS x0, NSOpenPanel
  SEND  openPanel
  mov   x19, x0
  SEND  runModal
  cmp   x0, #1                              // NSModalResponseOK
  b.ne  Lll_ret
  mov   x0, x19
  SEND  URL
  mov   x20, x0
  LDCLS x0, NSString                        // detects UTF-8/UTF-16/BOMs
  mov   x2, x20
  ADR   x3, g_encoding
  mov   x4, #0
  SEND  stringWithContentsOfURL_usedEncoding
  cbnz  x0, 1f
  LDCLS x0, NSString                        // anything else: Windows-1252
  mov   x2, x20
  mov   x3, #12
  mov   x4, #0
  SEND  stringWithContentsOfURL_encoding
  cbnz  x0, 1f
  ADR   x0, s_st_readerr
  mov   w1, #1
  bl    _set_status
  b     Lll_ret
1:
  mov   x2, x0
  LDG   x0, g_tv
  SEND  setString
  mov   x0, x20
  SEND  lastPathComponent
  mov   x1, x0
  ADR   x0, s_fmt_loaded
  bl    _format2
  mov   w1, #0
  bl    _set_status
  bl    _save_state
Lll_ret:
  EPILOGUE

// ---------------------------------------------------------------------------
// Data
// ---------------------------------------------------------------------------
.section __DATA,__data
.p2align 3
method_table:                               // selector, implementation, types
  .quad Lsel_openAll,  _ot_open_all,         cs_types_action
  .quad Lsel_loadList, _ot_load_list,        cs_types_action
  .quad Lsel_settingsChanged, _ot_settings_changed, cs_types_action
  .quad Lsel_applySchedule, _ot_apply_schedule, cs_types_action
  .quad Lsel_shouldTerminateAfterLastWindowClosed, _ot_should_terminate, cs_types_bool
  .quad Lsel_willTerminate, _ot_will_terminate, cs_types_action

edit_items:                                 // title, action, key
  .quad s_undo,   Lsel_undo,      s_key_z
  .quad s_redo,   Lsel_redo,      s_key_Z
  .quad s_cut,    Lsel_cut,       s_key_x
  .quad s_copy,   Lsel_copy_,     s_key_c
  .quad s_paste,  Lsel_paste,     s_key_v
  .quad s_selall, Lsel_selectAll, s_key_a

textview_off:                               // each called with NO
  .quad Lsel_setRichText
  .quad Lsel_setAutomaticQuoteSubstitutionEnabled
  .quad Lsel_setAutomaticDashSubstitutionEnabled
  .quad Lsel_setAutomaticTextReplacementEnabled
  .quad Lsel_setAutomaticSpellingCorrectionEnabled
  .quad Lsel_setContinuousSpellCheckingEnabled

restore_table:                              // defaults key, popup, item count
  .quad s_key_browser, g_pop_browser, NBROWSERS
  .quad s_key_mode,    g_pop_mode,    3
  .quad s_key_when,    g_pop_when,    NWHEN

browsers:
  .quad s_bn_default, 0,             s_bs_default, 0,           0,           0
  .quad s_bn_safari,  s_bid_safari,  s_bn_safari,  0,           0,           0
  .quad s_bn_chrome,  s_bid_chrome,  s_bs_chrome,  s_f_newwin2, s_f_incog,   0
  .quad s_bn_firefox, s_bid_firefox, s_bs_firefox, s_f_newwin1, s_f_ffpriv,  1
  .quad s_bn_edge,    s_bid_edge,    s_bs_edge,    s_f_newwin2, s_f_inpriv,  0
  .quad s_bn_brave,   s_bid_brave,   s_bn_brave,   s_f_newwin2, s_f_incog,   0
  .quad s_bn_opera,   s_bid_opera,   s_bn_opera,   s_f_newwin2, s_f_private, 0
  .quad s_bn_vivaldi, s_bid_vivaldi, s_bn_vivaldi, s_f_newwin2, s_f_incog,   0

modes:
  .quad s_mode_tabs, s_mode_window, s_mode_private
whens:
  .quad s_when_never, s_when_login, s_when_15, s_when_30, s_when_60, s_when_daily
interval_seconds:
  .quad 900, 1800, 3600
sched_messages:
  .quad s_st_sched_15, s_st_sched_30, s_st_sched_60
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

.zerofill __DATA,__bss,g_ctrl,8,3
.zerofill __DATA,__bss,g_content,8,3
.zerofill __DATA,__bss,g_tv,8,3
.zerofill __DATA,__bss,g_pop_browser,8,3
.zerofill __DATA,__bss,g_pop_mode,8,3
.zerofill __DATA,__bss,g_pop_when,8,3
.zerofill __DATA,__bss,g_picker,8,3
.zerofill __DATA,__bss,g_status,8,3
.zerofill __DATA,__bss,g_encoding,8,3
.zerofill __DATA,__bss,g_pending,8,3
.zerofill __DATA,__bss,g_done,8,3

.section __TEXT,__cstring,cstring_literals
cs_class_name:     .asciz "OTController"
cs_types_action:   .asciz "v@:@"
cs_types_bool:     .asciz "B@:@"
cs_block_sig:      .asciz "v24@?0@8@16"
cs_open_flag:      .asciz "--open"
cs_launchctl_path: .asciz "/bin/launchctl"
cs_launchctl_name: .asciz "launchctl"
cs_bootout:        .asciz "bootout"
cs_bootstrap:      .asciz "bootstrap"

NSSTR s_title,        "Open Multiple Tabs"
NSSTR s_hint,         "Websites to open, one per line:"
NSSTR s_sample,       "# Put each website on its own line. Lines starting with # are notes.\nwikipedia.org\nopenstreetmap.org\n"
NSSTR s_browser,      "Browser:"
NSSTR s_open_as,      "Open as:"
NSSTR s_open_auto,    "Open automatically:"
NSSTR s_load,         "Load from file..."
NSSTR s_open,         "Open now"
NSSTR s_empty,        ""
NSSTR s_return,       "\r"
NSSTR s_hash,         "#"
NSSTR s_scheme_sep,   "://"
NSSTR s_https,        "https://"
NSSTR s_probe_url,    "https://example.com"
NSSTR s_absoluteString, "absoluteString"
NSSTR s_open_flag,    "--open"
NSSTR s_key_urls,     "urls"
NSSTR s_key_browser,  "browser"
NSSTR s_key_mode,     "mode"
NSSTR s_key_when,     "when"
NSSTR s_key_time,     "time"

NSSTR s_mode_tabs,    "New tabs"
NSSTR s_mode_window,  "A new window"
NSSTR s_mode_private, "A private window"
NSSTR s_when_never,   "Only when I click Open now"
NSSTR s_when_login,   "When I start my Mac"
NSSTR s_when_15,      "Every 15 minutes"
NSSTR s_when_30,      "Every 30 minutes"
NSSTR s_when_60,      "Every hour"
NSSTR s_when_daily,   "Every day at"

NSSTR s_st_welcome,   "Replace the examples with your own websites, then click Open now."
NSSTR s_st_back,      "Ready. Click Open now (or press Cmd+Return)."
NSSTR s_st_nothing,   "Add at least one website first, one per line."
NSSTR s_st_readerr,   "Couldn't read that file."
NSSTR s_fmt_loaded,   "Loaded %@."
NSSTR s_fmt_tabs1,    "Opened %ld website in %@."
NSSTR s_fmt_tabsN,    "Opened %ld websites in %@."
NSSTR s_fmt_win1,     "Opened %ld website in a new %@ window."
NSSTR s_fmt_winN,     "Opened %ld websites in a new %@ window."
NSSTR s_fmt_priv1,    "Opened %ld website in a private %@ window."
NSSTR s_fmt_privN,    "Opened %ld websites in a private %@ window."
NSSTR s_fmt_fallback, "Opened %ld as tabs (new and private windows aren't available for %@)."
NSSTR s_fmt_missing,  "Couldn't find %@ on this Mac. Pick another browser."
NSSTR s_st_sched_off,   "Automatic opening is off."
NSSTR s_st_sched_login, "Done. Your websites will open each time you start your Mac."
NSSTR s_st_sched_15,    "Done. Your websites will open every 15 minutes."
NSSTR s_st_sched_30,    "Done. Your websites will open every 30 minutes."
NSSTR s_st_sched_60,    "Done. Your websites will open every hour."
NSSTR s_fmt_sched_daily, "Done. Your websites will open every day at %@."
NSSTR s_st_sched_fail,  "Couldn't set up automatic opening. Please try again."

NSSTR s_agent_path,   "Library/LaunchAgents/io.github.cs21b043.opentabs.plist"
NSSTR s_agent_label,  "io.github.cs21b043.opentabs"
NSSTR s_fmt_gui,      "gui/%u"
NSSTR s_fmt_gui_label, "gui/%u/io.github.cs21b043.opentabs"
NSSTR s_key_Label,    "Label"
NSSTR s_key_ProgramArguments, "ProgramArguments"
NSSTR s_key_RunAtLoad, "RunAtLoad"
NSSTR s_key_StartInterval, "StartInterval"
NSSTR s_key_StartCalendarInterval, "StartCalendarInterval"
NSSTR s_key_Hour,     "Hour"
NSSTR s_key_Minute,   "Minute"

NSSTR s_quit,         "Quit Open Multiple Tabs"
NSSTR s_edit,         "Edit"
NSSTR s_undo,         "Undo"
NSSTR s_redo,         "Redo"
NSSTR s_cut,          "Cut"
NSSTR s_copy,         "Copy"
NSSTR s_paste,        "Paste"
NSSTR s_selall,       "Select All"
NSSTR s_key_q,        "q"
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
CLS NSMenu
CLS NSMenuItem
CLS NSWindow
CLS NSTextField
CLS NSTextView
CLS NSFont
CLS NSPopUpButton
CLS NSButton
CLS NSColor
CLS NSUserDefaults
CLS NSCharacterSet
CLS NSMutableArray
CLS NSMutableDictionary
CLS NSURL
CLS NSWorkspace
CLS NSWorkspaceOpenConfiguration
CLS NSString
CLS NSOpenPanel
CLS NSBundle
CLS NSDatePicker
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
SEL addItem,               "addItem:"
SEL addItemWithTitle,      "addItemWithTitle:action:keyEquivalent:"
SEL addItemWithTitle_,     "addItemWithTitle:"
SEL setSubmenu,            "setSubmenu:"
SEL setMainMenu,           "setMainMenu:"
SEL terminate,             "terminate:"
SEL undo,                  "undo:"
SEL redo,                  "redo:"
SEL cut,                   "cut:"
SEL copy_,                 "copy:"
SEL paste,                 "paste:"
SEL selectAll,             "selectAll:"
SEL initWithContentRect,   "initWithContentRect:styleMask:backing:defer:"
SEL setTitle,              "setTitle:"
SEL setContentMinSize,     "setContentMinSize:"
SEL setReleasedWhenClosed, "setReleasedWhenClosed:"
SEL center,                "center"
SEL contentView,           "contentView"
SEL setFrame,              "setFrame:"
SEL setAutoresizingMask,   "setAutoresizingMask:"
SEL addSubview,            "addSubview:"
SEL labelWithString,       "labelWithString:"
SEL setLineBreakMode,      "setLineBreakMode:"
SEL scrollableTextView,    "scrollableTextView"
SEL setBorderType,         "setBorderType:"
SEL documentView,          "documentView"
SEL setRichText,           "setRichText:"
SEL setAutomaticQuoteSubstitutionEnabled,  "setAutomaticQuoteSubstitutionEnabled:"
SEL setAutomaticDashSubstitutionEnabled,   "setAutomaticDashSubstitutionEnabled:"
SEL setAutomaticTextReplacementEnabled,    "setAutomaticTextReplacementEnabled:"
SEL setAutomaticSpellingCorrectionEnabled, "setAutomaticSpellingCorrectionEnabled:"
SEL setContinuousSpellCheckingEnabled,     "setContinuousSpellCheckingEnabled:"
SEL setAllowsUndo,         "setAllowsUndo:"
SEL systemFontOfSize,      "systemFontOfSize:"
SEL setFont,               "setFont:"
SEL setTextContainerInset, "setTextContainerInset:"
SEL initWithFrame,         "initWithFrame:pullsDown:"
SEL selectItemAtIndex,     "selectItemAtIndex:"
SEL indexOfSelectedItem,   "indexOfSelectedItem"
SEL setTarget,             "setTarget:"
SEL setAction,             "setAction:"
SEL setHidden,             "setHidden:"
SEL setDatePickerStyle,    "setDatePickerStyle:"
SEL setDatePickerElements, "setDatePickerElements:"
SEL dateValue,             "dateValue"
SEL setDateValue,          "setDateValue:"
SEL date,                  "date"
SEL currentCalendar,       "currentCalendar"
SEL component,             "component:fromDate:"
SEL dateBySettingHour,     "dateBySettingHour:minute:second:ofDate:options:"
SEL localizedStringFromDate, "localizedStringFromDate:dateStyle:timeStyle:"
SEL buttonWithTitle,       "buttonWithTitle:target:action:"
SEL setKeyEquivalent,      "setKeyEquivalent:"
SEL setKeyEquivalentModifierMask, "setKeyEquivalentModifierMask:"
SEL setStringValue,        "setStringValue:"
SEL setTextColor,          "setTextColor:"
SEL systemRedColor,        "systemRedColor"
SEL secondaryLabelColor,   "secondaryLabelColor"
SEL standardUserDefaults,  "standardUserDefaults"
SEL stringForKey,          "stringForKey:"
SEL integerForKey,         "integerForKey:"
SEL objectForKey,          "objectForKey:"
SEL integerValue,          "integerValue"
SEL setObject,             "setObject:forKey:"
SEL setInteger,            "setInteger:forKey:"
SEL string,                "string"
SEL setString,             "setString:"
SEL copy,                  "copy"
SEL autorelease,           "autorelease"
SEL makeKeyAndOrderFront,  "makeKeyAndOrderFront:"
SEL makeFirstResponder,    "makeFirstResponder:"
SEL activateIgnoringOtherApps, "activateIgnoringOtherApps:"
SEL run,                   "run"
SEL newlineCharacterSet,   "newlineCharacterSet"
SEL whitespaceCharacterSet, "whitespaceCharacterSet"
SEL alphanumericCharacterSet, "alphanumericCharacterSet"
SEL invertedSet,           "invertedSet"
SEL componentsSeparatedByCharactersInSet, "componentsSeparatedByCharactersInSet:"
SEL array,                 "array"
SEL arrayWithArray,        "arrayWithArray:"
SEL dictionary,            "dictionary"
SEL count,                 "count"
SEL objectAtIndex,         "objectAtIndex:"
SEL subarrayWithRange,     "subarrayWithRange:"
SEL valueForKey,           "valueForKey:"
SEL addObjectsFromArray,   "addObjectsFromArray:"
SEL stringByTrimmingCharactersInSet, "stringByTrimmingCharactersInSet:"
SEL length,                "length"
SEL hasPrefix,             "hasPrefix:"
SEL isEqualToString,       "isEqualToString:"
SEL rangeOfString,         "rangeOfString:"
SEL substringToIndex,      "substringToIndex:"
SEL rangeOfCharacterFromSet, "rangeOfCharacterFromSet:"
SEL stringByAppendingString, "stringByAppendingString:"
SEL stringByAppendingPathComponent, "stringByAppendingPathComponent:"
SEL stringByDeletingLastPathComponent, "stringByDeletingLastPathComponent"
SEL UTF8String,            "UTF8String"
SEL URLWithString,         "URLWithString:"
SEL addObject,             "addObject:"
SEL sharedWorkspace,       "sharedWorkspace"
SEL URLForApplicationToOpenURL, "URLForApplicationToOpenURL:"
SEL URLForApplicationWithBundleIdentifier, "URLForApplicationWithBundleIdentifier:"
SEL bundleWithURL,         "bundleWithURL:"
SEL bundleIdentifier,      "bundleIdentifier"
SEL mainBundle,            "mainBundle"
SEL executablePath,        "executablePath"
SEL configuration,         "configuration"
SEL setArguments,          "setArguments:"
SEL setCreatesNewApplicationInstance, "setCreatesNewApplicationInstance:"
SEL openURLs,              "openURLs:withApplicationAtURL:configuration:completionHandler:"
SEL openApplicationAtURL,  "openApplicationAtURL:configuration:completionHandler:"
SEL numberWithBool,        "numberWithBool:"
SEL numberWithInteger,     "numberWithInteger:"
SEL writeToFile,           "writeToFile:atomically:"
SEL defaultManager,        "defaultManager"
SEL removeItemAtPath,      "removeItemAtPath:error:"
SEL createDirectoryAtPath, "createDirectoryAtPath:withIntermediateDirectories:attributes:error:"
SEL cancelPreviousPerformRequestsWithTarget, "cancelPreviousPerformRequestsWithTarget:selector:object:"
SEL performSelector,       "performSelector:withObject:afterDelay:"
SEL stringWithFormat,      "stringWithFormat:"
SEL openPanel,             "openPanel"
SEL runModal,              "runModal"
SEL URL,                   "URL"
SEL stringWithContentsOfURL_usedEncoding, "stringWithContentsOfURL:usedEncoding:error:"
SEL stringWithContentsOfURL_encoding,     "stringWithContentsOfURL:encoding:error:"
SEL lastPathComponent,     "lastPathComponent"
SEL openAll,               "openAll:"
SEL loadList,              "loadList:"
SEL settingsChanged,       "settingsChanged:"
SEL applySchedule,         "applySchedule:"
SEL shouldTerminateAfterLastWindowClosed, "applicationShouldTerminateAfterLastWindowClosed:"
SEL willTerminate,         "applicationWillTerminate:"

.section __DATA,__objc_imageinfo,regular,no_dead_strip
L_OBJC_IMAGE_INFO: .long 0, 64
