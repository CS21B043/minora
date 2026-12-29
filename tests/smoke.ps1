# Smoke test for Minora.exe on the windows-latest GitHub runner (Chrome, Edge
# and Firefox are installed there). The window is drawn by Minora itself, so
# there are no buttons for UI Automation to find: this test sends clicks to
# places in the 640 x 520 view, and checks what Minora saves and starts.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class W {
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
    [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] public static extern bool PostMessageW(IntPtr h, uint m, IntPtr w, IntPtr l);
}
'@

$repo = (Resolve-Path "$PSScriptRoot\..").Path
$work = Join-Path ([IO.Path]::GetTempPath()) 'minora-smoke'
Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory $work | Out-Null
Copy-Item "$repo\windows\Minora.exe" $work
$exe  = "$work\Minora.exe"
$key  = 'HKCU:\Software\Minora'
$run  = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'

function Fail($why) { Shot 'screenshot-failure'; throw $why }

function Shot($name) {
    $b   = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height
    $g   = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size)
    $bmp.Save("$repo\$name.png")
    $g.Dispose(); $bmp.Dispose()
}

# runs Minora and waits for it alone (Start-Process -Wait would also wait
# for the browser it starts, which never exits)
function Minora([string[]]$argv) {
    $p = Start-Process $exe -ArgumentList $argv -WorkingDirectory $env:SystemRoot -PassThru
    $p.Handle | Out-Null                          # keeps the exit code readable
    if (-not $p.WaitForExit(30000)) { $p.Kill(); Fail "Minora $argv did not finish" }
    if ($p.ExitCode -ne 0) { Fail "Minora $argv exited with $($p.ExitCode)" }
}

function Seed($sites, $browser, $mode) {
    Remove-Item $key -Recurse -Force -ErrorAction SilentlyContinue
    New-Item $key | Out-Null
    Set-ItemProperty $key Sites0 $sites
    Set-ItemProperty $key Browser $browser -Type DWord
    Set-ItemProperty $key Mode $mode -Type DWord
}

function EdgeArgs {
    (Get-CimInstance Win32_Process -Filter "Name='msedge.exe'" | ForEach-Object CommandLine) -join "`n"
}

function Kill-Edge {
    Get-Process msedge -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Seconds 1
}

# a click at (x, y) in view units: Minora's view is 640 wide at any DPI
function Click($p, $x, $y) {
    $r = New-Object W+RECT
    [W]::GetClientRect($p.MainWindowHandle, [ref]$r) | Out-Null
    $s  = ($r.R - $r.L) / 640.0
    $lp = ([int]($y * $s) -shl 16) -bor [int]($x * $s)
    [W]::PostMessageW($p.MainWindowHandle, 0x201, [IntPtr]1, [IntPtr]$lp) | Out-Null
    [W]::PostMessageW($p.MainWindowHandle, 0x202, [IntPtr]0, [IntPtr]$lp) | Out-Null
    Start-Sleep -Milliseconds 700
}

# (through cmd: "not found" on stderr must not stop the test)
function TaskExists($name) {
    cmd /c "schtasks.exe /Query /TN `"$name`" >nul 2>&1"
    $LASTEXITCODE -eq 0
}

# ---------------------------------------------------------------------------
Write-Host '1. pictures of the window: each time of day, editing, a message'
Remove-Item $key -Recurse -Force -ErrorAction SilentlyContinue
foreach ($h in 8, 14, 19, 23) {
    $env:MINORA_HOUR = "$h"
    Minora '--shot', "`"$repo\screenshot-home-$h.png`""
}
$env:MINORA_HOUR = '8'
Minora '--shot', "`"$repo\screenshot-edit.png`"", 'edit'
Minora '--shot', "`"$repo\screenshot-toast.png`"", 'toast'
# sharper pictures (twice the size) for the Microsoft Store listing
$env:MINORA_SCALE = '2'
foreach ($h in 8, 19) {
    $env:MINORA_HOUR = "$h"
    Minora '--shot', "`"$repo\screenshot-store-home-$h.png`""
}
$env:MINORA_HOUR = '8'
Minora '--shot', "`"$repo\screenshot-store-edit.png`"", 'edit'
$env:MINORA_HOUR = '14'
Minora '--shot', "`"$repo\screenshot-store-toast.png`"", 'toast'
Minora '--shot', "`"$repo\screenshot-store-rate.png`"", 'rate'
Remove-Item Env:\MINORA_SCALE
Remove-Item Env:\MINORA_HOUR
foreach ($f in Get-ChildItem "$repo\screenshot-*.png") {
    Write-Host "  $($f.Name): $($f.Length) bytes"
    if ($f.Length -lt 10000) { Fail "$($f.Name) looks empty" }
}

# ---------------------------------------------------------------------------
Write-Host '2. --open: no scheme, a # note, blank lines and spaces -> Edge, as tabs'
Kill-Edge
Seed "example.com`n# a note`n`n  https://www.iana.org/help/example-domains  " 2 0
Minora '--open', '0'
Start-Sleep -Seconds 3
$a = EdgeArgs
Write-Host "  msedge: $(($a -split "`n")[0])"
if ($a -notlike '*https://example.com*') { Fail 'Edge did not get https://example.com' }
if ($a -notlike '*https://www.iana.org/help/example-domains*') { Fail 'Edge did not get the iana URL' }
Kill-Edge

Write-Host '3. --open in a new window'
Seed 'example.com' 2 1
Minora '--open', '0'
Start-Sleep -Seconds 3
if ((EdgeArgs) -notlike '*--new-window*') { Fail 'Edge was not asked for a new window' }
Kill-Edge

# ---------------------------------------------------------------------------
Write-Host '4. the window: play, edit, schedules, back, close'
Seed 'example.com' 2 0
$p = Start-Process $exe -WorkingDirectory $env:SystemRoot -PassThru
for ($i = 0; $i -lt 50 -and $p.MainWindowHandle -eq 0 -and -not $p.HasExited; $i++) {
    Start-Sleep -Milliseconds 200; $p.Refresh()
}
if ($p.HasExited) { Fail "Minora exited on startup (code $($p.ExitCode))" }
if ($p.MainWindowHandle -eq 0) { Fail 'Minora never showed a window' }
if ($p.MainWindowTitle -ne 'Minora') { Fail "window title: '$($p.MainWindowTitle)'" }
Start-Sleep -Milliseconds 800
Shot 'screenshot-1-start'

Click $p 175 383                                  # play on the first card
Start-Sleep -Seconds 3
if ((EdgeArgs) -notlike '*https://example.com*') { Fail 'play did not open Edge' }
Shot 'screenshot-2-opened'
Kill-Edge

Click $p 60 240                                   # the card: edit it
Shot 'screenshot-3-edit'

Click $p 420 326                                  # Every day at ...
Start-Sleep -Seconds 4
if ((Get-ItemProperty $key).When0 -ne 5) { Fail 'every day was not saved' }
if (-not (TaskExists 'Minora\Moment 1')) { Fail 'no daily task in Task Scheduler' }
Shot 'screenshot-4-daily'

Click $p 420 276                                  # When I sign in
Start-Sleep -Seconds 4
$v = (Get-ItemProperty $run -ErrorAction SilentlyContinue).'Minora 1'
Write-Host "  Run value: $v"
if ($v -notlike '*Minora.exe" --open 0') { Fail 'sign-in was not set up' }
if (TaskExists 'Minora\Moment 1') { Fail 'the daily task was not removed' }

Click $p 420 376                                  # Every 30 minutes
Start-Sleep -Seconds 4
if ((Get-ItemProperty $key).When0 -ne 3) { Fail 'every 30 minutes was not saved' }
if (-not (TaskExists 'Minora\Moment 1')) { Fail 'no repeating task in Task Scheduler' }
if ((Get-ItemProperty $run -ErrorAction SilentlyContinue).'Minora 1') { Fail 'sign-in was not removed' }

Click $p 420 226                                  # When I tap
Start-Sleep -Seconds 4
if (TaskExists 'Minora\Moment 1') { Fail 'the repeating task was not removed' }

Click $p 41 191                                   # back
Click $p 46 484                                   # the first browser icon
Shot 'screenshot-5-home'
if ($p.HasExited) { Fail 'Minora crashed' }

$p.CloseMainWindow() | Out-Null
if (-not $p.WaitForExit(5000)) { Fail 'Minora did not close' }
if ($p.ExitCode -ne 0) { Fail "exit code $($p.ExitCode)" }

Write-Host 'All smoke tests passed.'
exit 0
