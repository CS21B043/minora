# Smoke test for OpenTabs.exe: starts the real app, drives it through UI
# Automation, and checks what a user would see. Runs on the windows-latest
# GitHub runner (Chrome, Edge and Firefox installed; Brave is not).
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Windows.Forms, System.Drawing

$repo = (Resolve-Path "$PSScriptRoot\..").Path
$work = Join-Path ([IO.Path]::GetTempPath()) 'opentabs-smoke'
Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory $work | Out-Null
Copy-Item "$repo\windows\OpenTabs.exe" $work

$AE    = [System.Windows.Automation.AutomationElement]
$CT    = [System.Windows.Automation.ControlType]
$Scope = [System.Windows.Automation.TreeScope]::Descendants

function Fail($why) { Shot 'screenshot-failure'; throw $why }

function Shot($name) {
    $b   = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height
    $g   = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size)
    $bmp.Save("$repo\$name.png")
    $g.Dispose(); $bmp.Dispose()
}

function All($root, $type) {
    $root.FindAll($Scope, (New-Object System.Windows.Automation.PropertyCondition($AE::ControlTypeProperty, $type)))
}

function Start-App {
    # started from another folder on purpose: the app must find urls.txt
    # next to the exe, not in the current directory
    $p = Start-Process "$work\OpenTabs.exe" -WorkingDirectory $env:SystemRoot -PassThru
    for ($i = 0; $i -lt 50 -and $p.MainWindowHandle -eq 0 -and -not $p.HasExited; $i++) {
        Start-Sleep -Milliseconds 200; $p.Refresh()
    }
    if ($p.HasExited) { Fail "OpenTabs exited on startup (code $($p.ExitCode))" }
    if ($p.MainWindowHandle -eq 0) { Fail 'OpenTabs never showed a window' }
    Start-Sleep -Milliseconds 500
    $p
}

function EditText($win) {
    $edit = (All $win $CT::Edit)[0]
    $edit.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).Current.Value
}

function StatusLine($win) {
    # the static texts are the hint, "Browser:" and the status line (last)
    $texts = @(All $win $CT::Text | ForEach-Object { $_.Current.Name })
    "  texts: $($texts -join ' | ')" | Write-Host
    $texts[-1]
}

function ClickOpen($win) {
    $btn = @(All $win $CT::Button | Where-Object { ($_.Current.Name -replace '&', '') -eq 'Open all' })[0]
    if (-not $btn) { Fail 'no "Open all" button' }
    $btn.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
    Start-Sleep -Seconds 3
}

function Stop-App($p) {
    $p.CloseMainWindow() | Out-Null
    if (-not $p.WaitForExit(5000)) { Fail 'OpenTabs did not close' }
    if ($p.ExitCode -ne 0) { Fail "exit code $($p.ExitCode)" }
}

# ---------------------------------------------------------------------------
Write-Host '1. restores urls.txt (UTF-8, LF line endings, comment, blanks, no scheme) and the browser'
[IO.File]::WriteAllText("$work\urls.txt", "# test list`n`nexample.com`n  https://www.iana.org/help/example-domains  `n")
[IO.File]::WriteAllText("$work\OpenTabs.ini", "[OpenTabs]`r`nBrowser=3`r`n")   # 3 = Microsoft Edge

$p   = Start-App
$win = $AE::FromHandle($p.MainWindowHandle)
if ($p.MainWindowTitle -ne 'Open Multiple Tabs') { Fail "window title: '$($p.MainWindowTitle)'" }
$text = EditText $win
Write-Host "  edit box: $($text -replace "`r", '\r' -replace "`n", '\n')"
if ($text -notmatch "example\.com\r\n") { Fail 'urls.txt not loaded / line endings not converted' }
$combo = (All $win $CT::ComboBox)[0]
$sel = $combo.GetCurrentPattern([System.Windows.Automation.SelectionPattern]::Pattern).Current.GetSelection()[0].Current.Name
Write-Host "  browser: $sel"
if ($sel -ne 'Microsoft Edge') { Fail "browser from OpenTabs.ini not restored: '$sel'" }
if ((StatusLine $win) -notlike 'Loaded urls.txt*') { Fail 'startup status line' }
Shot 'screenshot-1-start'

# ---------------------------------------------------------------------------
Write-Host '2. typing marks the list as changed'
(All $win $CT::Edit)[0].SetFocus()
[System.Windows.Forms.SendKeys]::SendWait('^{END}{ENTER}github.com/CS21B043')
Start-Sleep -Milliseconds 500
if ((EditText $win) -notmatch 'github\.com/CS21B043') { Fail 'typing did not reach the edit box' }

# ---------------------------------------------------------------------------
Write-Host '3. Open all -> Edge gets 3 URLs, the list is saved'
$edgeBefore = @(Get-Process msedge -ErrorAction SilentlyContinue).Count
ClickOpen $win
$status = StatusLine $win
if ($status -ne 'Opened 3 tabs in Edge.') { Fail "status after open: '$status'" }
$edgeAfter = @(Get-Process msedge -ErrorAction SilentlyContinue).Count
Write-Host "  msedge processes: $edgeBefore -> $edgeAfter"
if ($edgeAfter -le $edgeBefore -and $edgeAfter -eq 0) { Fail 'Edge was not started' }
$cmdlines = Get-CimInstance Win32_Process -Filter "Name='msedge.exe'" | ForEach-Object CommandLine
$all = $cmdlines -join "`n"
foreach ($u in 'https://example.com', 'https://www.iana.org/help/example-domains', 'https://github.com/CS21B043') {
    if ($all -notlike "*$u*") { Write-Host "  (note: '$u' not visible in msedge command lines)" }
}
Shot 'screenshot-2-opened'
$saved = [IO.File]::ReadAllText("$work\urls.txt")
if ($saved -notmatch 'github\.com/CS21B043') { Fail 'urls.txt not saved after Open all' }
Get-Process msedge -ErrorAction SilentlyContinue | Stop-Process -Force
Stop-App $p

# ---------------------------------------------------------------------------
Write-Host '4. a browser that is not installed gives a readable error, not a crash'
[IO.File]::WriteAllText("$work\OpenTabs.ini", "[OpenTabs]`r`nBrowser=4`r`n")   # 4 = Brave
$p   = Start-App
$win = $AE::FromHandle($p.MainWindowHandle)
if ((EditText $win) -notmatch 'github\.com/CS21B043') { Fail 'saved list not restored on restart' }
ClickOpen $win
$status = StatusLine $win
if ($status -notlike "Couldn't start Brave*") { Fail "status for missing browser: '$status'" }
if ($p.HasExited) { Fail 'crashed after a failed launch' }
Shot 'screenshot-3-missing-browser'

# ---------------------------------------------------------------------------
Write-Host '5. switching browser is remembered'
$combo = (All $win $CT::ComboBox)[0]
$combo.GetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern).Expand()
Start-Sleep -Milliseconds 300
$item = $combo.FindFirst($Scope, (New-Object System.Windows.Automation.PropertyCondition($AE::NameProperty, 'Mozilla Firefox')))
$item.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Select()
$combo.GetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern).Collapse()
Stop-App $p
$ini = [IO.File]::ReadAllText("$work\OpenTabs.ini")
Write-Host "  ini: $ini"
if ($ini -notmatch 'Browser=2') { Fail 'browser choice not saved' }

Write-Host 'All smoke tests passed.'
