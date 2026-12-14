// =============================================================================
//  OpenTabs for macOS: open a list of URLs in the browser of your choice.
//
//  Pure ARM64 assembly. No Objective-C or Swift source: the UI is AppKit,
//  driven directly through the Objective-C runtime (objc_msgSend).
//  Selector, class and NSString references are emitted into the same Mach-O
//  sections clang uses (__objc_selrefs, __objc_classrefs, __cfstring), so dyld
//  resolves them at load time and the app makes no lookups at runtime.
//
//  Build:  macos/build.sh   (Xcode command line tools: clang is only the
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

.set NBROWSERS, 8
.set BROWSER_SIZE, 24

// ---------------------------------------------------------------------------
.text
.globl _main
.p2align 2
_main:
  PROLOGUE
  bl    _objc_autoreleasePoolPush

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
  mov   x22, #4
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
  RECT  0, 0, 600, 480
  mov   x2, #15                             // titled|closable|miniaturizable|resizable
  mov   x3, #2                              // NSBackingStoreBuffered
  mov   x4, #0
  SEND  initWithContentRect
  mov   x21, x0                             // x21 = window
  ADR   x2, s_title
  SEND  setTitle
  mov   x0, x21
  mov   w9, #480
  scvtf d0, w9
  mov   w9, #320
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

  //   [hint ..........................................................]
  //   [URL box .......................................................]
  //   [Browser: [popup......]]            [Load list...] [Open all]
  //   [status ........................................................]
  LDCLS x0, NSTextField
  ADR   x2, s_hint
  SEND  labelWithString
  RECT  12, 454, 576, 16
  mov   x2, #(WIDTH | MIN_Y)
  bl    _place

  LDCLS x0, NSTextView
  SEND  scrollableTextView
  mov   x22, x0
  mov   x2, #2                              // NSBezelBorder
  SEND  setBorderType
  mov   x0, x22
  RECT  12, 78, 576, 368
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
  fmov  d0, #12.0
  movi  d1, #0                              // NSFontWeightRegular
  SEND  monospacedSystemFontOfSize
  mov   x2, x0
  mov   x0, x22
  SEND  setFont
  mov   x0, x22
  fmov  d0, #4.0
  fmov  d1, #4.0
  SEND  setTextContainerInset

  LDCLS x0, NSTextField
  ADR   x2, s_browser
  SEND  labelWithString
  RECT  12, 45, 62, 16
  mov   x2, #MAX_Y
  bl    _place

  LDCLS x0, NSPopUpButton
  SEND  alloc
  RECT  76, 40, 190, 26
  mov   x2, #0
  SEND  initWithFrame
  mov   x23, x0
  STG   x23, g_popup, x9
  ADR   x24, browsers
  mov   x25, #NBROWSERS
4:
  mov   x0, x23
  ldr   x2, [x24]
  SEND  addItemWithTitle_
  add   x24, x24, #BROWSER_SIZE
  subs  x25, x25, #1
  b.ne  4b
  mov   x0, x23
  RECT  76, 40, 190, 26
  mov   x2, #MAX_Y
  bl    _place

  LDCLS x0, NSButton
  ADR   x2, s_load
  mov   x3, x20
  LDSEL x4, loadList
  SEND  buttonWithTitle
  RECT  354, 36, 116, 32
  mov   x2, #(MIN_X | MAX_Y)
  bl    _place

  LDCLS x0, NSButton
  ADR   x2, s_open
  mov   x3, x20
  LDSEL x4, openAll
  SEND  buttonWithTitle
  mov   x23, x0
  ADR   x2, s_return                        // Cmd+Return = Open all
  SEND  setKeyEquivalent
  mov   x0, x23
  mov   x2, #0x100000                       // NSEventModifierFlagCommand
  SEND  setKeyEquivalentModifierMask
  mov   x0, x23
  RECT  474, 36, 114, 32
  mov   x2, #(MIN_X | MAX_Y)
  bl    _place

  LDCLS x0, NSTextField
  ADR   x2, s_empty
  SEND  labelWithString
  STG   x0, g_status, x9
  RECT  12, 12, 576, 16
  mov   x2, #(WIDTH | MAX_Y)
  bl    _place

  // --- restore the last list and browser
  LDCLS x0, NSUserDefaults
  SEND  standardUserDefaults
  mov   x23, x0
  ADR   x2, s_key_urls
  SEND  stringForKey
  ADR   x24, s_st_welcome
  cbz   x0, 5f
  mov   x2, x0
  mov   x0, x22
  SEND  setString
  ADR   x24, s_st_back
5:
  mov   x0, x24
  mov   w1, #0
  bl    _set_status
  mov   x0, x23
  ADR   x2, s_key_browser
  SEND  integerForKey
  cmp   x0, #NBROWSERS
  b.hs  6f
  mov   x2, x0
  LDG   x0, g_popup
  SEND  selectItemAtIndex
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
  mov   x0, x19
  SEND  run                                 // returns only at exit
  mov   w0, #0
  EPILOGUE

// ---------------------------------------------------------------------------
// _place(x0 = view, x2 = autoresizing mask, d0-d3 = frame) -> x0 = view
// ---------------------------------------------------------------------------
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

// ---------------------------------------------------------------------------
// _set_status(x0 = NSString, w1 = 1 for an error)
// ---------------------------------------------------------------------------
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

// ---------------------------------------------------------------------------
// _format2(x0 = format, x1, x2 = arguments) -> [NSString stringWithFormat:]
// (variadic, so the two arguments travel on the stack)
// ---------------------------------------------------------------------------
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

// ---------------------------------------------------------------------------
// _save_state: remember the list and the browser (NSUserDefaults)
// ---------------------------------------------------------------------------
.p2align 2
_save_state:
  stp   x29, x30, [sp, #-32]!
  mov   x29, sp
  stp   x19, x20, [sp, #16]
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
  LDG   x0, g_popup
  SEND  indexOfSelectedItem
  mov   x2, x0
  mov   x0, x19
  ADR   x3, s_key_browser
  SEND  setInteger
  ldp   x19, x20, [sp, #16]
  ldp   x29, x30, [sp], #32
  ret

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

// -- Open all ----------------------------------------------------------------
//   split into lines, trim, skip blanks and # comments,
//   add https:// where there's no scheme, then hand every URL to the chosen
//   browser in ONE call, so they open as tabs of one window.
.p2align 2
_ot_open_all:
  PROLOGUE
  LDG   x0, g_tv
  SEND  string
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
Loa_line:
  cmp   x23, x22
  b.hs  Loa_parsed
  mov   x0, x19
  mov   x2, x23
  SEND  objectAtIndex
  mov   x2, x20
  SEND  stringByTrimmingCharactersInSet
  mov   x24, x0
  SEND  length
  cbz   x0, Loa_next
  mov   x0, x24
  ADR   x2, s_hash
  SEND  hasPrefix
  tst   w0, #0xff                           // BOOL: only the low byte counts
  b.ne  Loa_next
  mov   x0, x24                             // scheme = letters/digits then "://"
  ADR   x2, s_scheme_sep
  SEND  rangeOfString
  cmp   x0, x26
  b.eq  Loa_prefix
  cbz   x0, Loa_prefix
  mov   x2, x0
  mov   x0, x24
  SEND  substringToIndex
  mov   x2, x25
  SEND  rangeOfCharacterFromSet
  cmp   x0, x26
  b.eq  Loa_url
Loa_prefix:
  ADR   x0, s_https
  mov   x2, x24
  SEND  stringByAppendingString
  mov   x24, x0
Loa_url:
  LDCLS x0, NSURL
  mov   x2, x24
  SEND  URLWithString
  cbz   x0, Loa_next
  mov   x2, x0
  mov   x0, x21
  SEND  addObject
Loa_next:
  add   x23, x23, #1
  b     Loa_line

Loa_parsed:
  mov   x0, x21
  SEND  count
  mov   x27, x0                             // x27 = how many
  cbnz  x27, 1f
  ADR   x0, s_st_nothing
  mov   w1, #1
  bl    _set_status
  b     Loa_ret
1:
  LDG   x0, g_popup
  SEND  indexOfSelectedItem
  cmp   x0, #NBROWSERS
  b.lo  2f
  mov   x0, #0
2:
  mov   x9, #BROWSER_SIZE
  ADR   x28, browsers
  madd  x28, x0, x9, x28                    // x28 = browser table entry
  LDCLS x0, NSWorkspace
  SEND  sharedWorkspace
  mov   x19, x0
  ldr   x2, [x28, #8]                       // bundle id, or 0 for the default
  cbnz  x2, 3f
  LDCLS x0, NSURL
  ADR   x2, s_probe_url
  SEND  URLWithString
  mov   x2, x0
  mov   x0, x19
  SEND  URLForApplicationToOpenURL
  b     4f
3:
  mov   x0, x19
  SEND  URLForApplicationWithBundleIdentifier
4:
  mov   x20, x0                             // x20 = the browser app, or nil
  cbnz  x20, 5f
  ADR   x0, s_fmt_missing
  ldr   x1, [x28, #16]
  bl    _format2
  mov   w1, #1
  bl    _set_status
  b     Loa_ret
5:
  LDCLS x0, NSWorkspaceOpenConfiguration
  SEND  configuration
  mov   x4, x0
  mov   x0, x19
  mov   x2, x21
  mov   x3, x20
  mov   x5, #0                              // no completion handler
  SEND  openURLs
  ADR   x0, s_fmt_opened1
  cmp   x27, #1
  b.eq  6f
  ADR   x0, s_fmt_openedN
6:
  mov   x1, x27
  ldr   x2, [x28, #16]
  bl    _format2
  mov   w1, #0
  bl    _set_status
  bl    _save_state
Loa_ret:
  EPILOGUE

// -- Load list... ------------------------------------------------------------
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

browsers:                                   // menu title, bundle id, short name
  .quad s_bn_default, 0,             s_bs_default
  .quad s_bn_safari,  s_bid_safari,  s_bn_safari
  .quad s_bn_chrome,  s_bid_chrome,  s_bs_chrome
  .quad s_bn_firefox, s_bid_firefox, s_bs_firefox
  .quad s_bn_edge,    s_bid_edge,    s_bs_edge
  .quad s_bn_brave,   s_bid_brave,   s_bn_brave
  .quad s_bn_opera,   s_bid_opera,   s_bn_opera
  .quad s_bn_vivaldi, s_bid_vivaldi, s_bn_vivaldi

.zerofill __DATA,__bss,g_content,8,3
.zerofill __DATA,__bss,g_tv,8,3
.zerofill __DATA,__bss,g_popup,8,3
.zerofill __DATA,__bss,g_status,8,3
.zerofill __DATA,__bss,g_encoding,8,3

.section __TEXT,__cstring,cstring_literals
cs_class_name:   .asciz "OTController"
cs_types_action: .asciz "v@:@"
cs_types_bool:   .asciz "B@:@"

NSSTR s_title,        "Open Multiple Tabs"
NSSTR s_hint,         "One URL per line. Lines starting with # are skipped."
NSSTR s_browser,      "Browser:"
NSSTR s_load,         "Load list..."
NSSTR s_open,         "Open all"
NSSTR s_empty,        ""
NSSTR s_return,       "\r"
NSSTR s_hash,         "#"
NSSTR s_scheme_sep,   "://"
NSSTR s_https,        "https://"
NSSTR s_probe_url,    "https://example.com"
NSSTR s_key_urls,     "urls"
NSSTR s_key_browser,  "browser"
NSSTR s_st_welcome,   "Type or paste URLs above, pick a browser, then click Open all (or press Cmd+Return)."
NSSTR s_st_back,      "Your last list is restored. Click Open all (or press Cmd+Return)."
NSSTR s_st_nothing,   "There's nothing to open yet. Add some URLs above, one per line."
NSSTR s_st_readerr,   "Couldn't read that file."
NSSTR s_fmt_loaded,   "Loaded %@."
NSSTR s_fmt_opened1,  "Opened %ld tab in %@."
NSSTR s_fmt_openedN,  "Opened %ld tabs in %@."
NSSTR s_fmt_missing,  "Couldn't find %@. Is it installed? Try another browser from the list."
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
CLS NSURL
CLS NSWorkspace
CLS NSWorkspaceOpenConfiguration
CLS NSString
CLS NSOpenPanel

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
SEL monospacedSystemFontOfSize, "monospacedSystemFontOfSize:weight:"
SEL setFont,               "setFont:"
SEL setTextContainerInset, "setTextContainerInset:"
SEL initWithFrame,         "initWithFrame:pullsDown:"
SEL selectItemAtIndex,     "selectItemAtIndex:"
SEL indexOfSelectedItem,   "indexOfSelectedItem"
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
SEL count,                 "count"
SEL objectAtIndex,         "objectAtIndex:"
SEL stringByTrimmingCharactersInSet, "stringByTrimmingCharactersInSet:"
SEL length,                "length"
SEL hasPrefix,             "hasPrefix:"
SEL rangeOfString,         "rangeOfString:"
SEL substringToIndex,      "substringToIndex:"
SEL rangeOfCharacterFromSet, "rangeOfCharacterFromSet:"
SEL stringByAppendingString, "stringByAppendingString:"
SEL URLWithString,         "URLWithString:"
SEL addObject,             "addObject:"
SEL sharedWorkspace,       "sharedWorkspace"
SEL URLForApplicationToOpenURL, "URLForApplicationToOpenURL:"
SEL URLForApplicationWithBundleIdentifier, "URLForApplicationWithBundleIdentifier:"
SEL configuration,         "configuration"
SEL openURLs,              "openURLs:withApplicationAtURL:configuration:completionHandler:"
SEL stringWithFormat,      "stringWithFormat:"
SEL openPanel,             "openPanel"
SEL runModal,              "runModal"
SEL URL,                   "URL"
SEL stringWithContentsOfURL_usedEncoding, "stringWithContentsOfURL:usedEncoding:error:"
SEL stringWithContentsOfURL_encoding,     "stringWithContentsOfURL:encoding:error:"
SEL lastPathComponent,     "lastPathComponent"
SEL openAll,               "openAll:"
SEL loadList,              "loadList:"
SEL shouldTerminateAfterLastWindowClosed, "applicationShouldTerminateAfterLastWindowClosed:"
SEL willTerminate,         "applicationWillTerminate:"

.section __DATA,__objc_imageinfo,regular,no_dead_strip
L_OBJC_IMAGE_INFO: .long 0, 64
