# Smoke test for the Microsoft Store package, on the windows-latest runner.
# Signs windows\Minora-test.msix with a throwaway test certificate, installs
# it, and checks what only the packaged version does differently:
#   - the app alias (minora.exe) runs it, with --shot and --open
#   - "when I sign in" switches the package's startup task on and off
#   - the sign-in copy (MinoraStart.exe) opens those moments
#   - daily schedules go through the alias, and the task really runs
# With -FromStore it installs the published app from the Microsoft Store
# (through winget) instead, and checks the Store-signed package the same way.
param([switch]$FromStore)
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

$repo  = (Resolve-Path "$PSScriptRoot\..").Path
$msix  = "$repo\windows\Minora-test.msix"
$key   = 'HKCU:\Software\Minora'
$alias = "$env:LOCALAPPDATA\Microsoft\WindowsApps\minora.exe"

function Fail($why) { Shot 'screenshot-msix-failure'; throw $why }

function Shot($name) {
    $b   = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height
    $g   = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size)
    $bmp.Save("$repo\$name.png")
    $g.Dispose(); $bmp.Dispose()
}

function EdgeArgs {
    (Get-CimInstance Win32_Process -Filter "Name='msedge.exe'" | ForEach-Object CommandLine) -join "`n"
}
function Kill-Edge {
    Get-Process msedge -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Seconds 1
}
function Expect-Edge($url, $what) {
    for ($i = 0; $i -lt 20 -and (EdgeArgs) -notlike "*$url*"; $i++) { Start-Sleep -Milliseconds 500 }
    if ((EdgeArgs) -notlike "*$url*") { Fail "$what did not open $url in Edge" }
    Write-Host "  ok: $what opened $url"
}

# runs the alias and waits for that process alone
function Alias([string[]]$argv) {
    $p = Start-Process $alias -ArgumentList $argv -PassThru
    $p.Handle | Out-Null
    if (-not $p.WaitForExit(30000)) { $p.Kill(); Fail "minora $argv did not finish" }
    if ($p.ExitCode -ne 0) { Fail "minora $argv exited with $($p.ExitCode)" }
}

function Open-Window {
    Get-Process Minora -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Process $alias | Out-Null
    for ($i = 0; $i -lt 50; $i++) {
        $p = Get-Process Minora -ErrorAction SilentlyContinue | Where-Object MainWindowHandle -ne 0 | Select-Object -First 1
        if ($p) { Start-Sleep -Milliseconds 800; return $p }
        Start-Sleep -Milliseconds 200
    }
    Fail 'the packaged Minora never showed a window'
}
function Close-Window($p) {
    $p.CloseMainWindow() | Out-Null
    if (-not $p.WaitForExit(5000)) { Fail 'Minora did not close' }
}

function Click($p, $x, $y) {
    $r = New-Object W+RECT
    [W]::GetClientRect($p.MainWindowHandle, [ref]$r) | Out-Null
    $s  = ($r.R - $r.L) / 640.0
    $lp = ([int]($y * $s) -shl 16) -bor [int]($x * $s)
    [W]::PostMessageW($p.MainWindowHandle, 0x201, [IntPtr]1, [IntPtr]$lp) | Out-Null
    [W]::PostMessageW($p.MainWindowHandle, 0x202, [IntPtr]0, [IntPtr]$lp) | Out-Null
    Start-Sleep -Milliseconds 700
}

function TaskExists($name) {
    cmd /c "schtasks.exe /Query /TN `"$name`" >nul 2>&1"
    $LASTEXITCODE -eq 0
}

# where Windows keeps a packaged app's startup task: State 2 = on
function SignInState {
    $k = "HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\SystemAppData\$pfn\MinoraSignIn"
    (Get-ItemProperty $k -ErrorAction SilentlyContinue).State
}

# ---------------------------------------------------------------------------
if ($FromStore) {
    Write-Host '1. install Minora from the Microsoft Store'
    winget install --id 9PBKM4WL8JJF --source msstore --silent `
        --accept-package-agreements --accept-source-agreements --disable-interactivity | Out-Host
    $pkg = Get-AppxPackage -Name 'DhananjayanSudhakar.Minora'
    if (-not $pkg) { Fail "the Store package did not install (winget exit $LASTEXITCODE)" }
    Write-Host "  signature: $($pkg.SignatureKind), version $($pkg.Version)"
    if ($pkg.SignatureKind -ne 'Store') { Fail "expected a Store signature, got $($pkg.SignatureKind)" }
} else {
Write-Host '1. sign the test package and install it'
$sdk = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\10.*\x64\signtool.exe" |
    Sort-Object FullName | Select-Object -Last 1
$pw   = ConvertTo-SecureString -String 'minora-test' -Force -AsPlainText
$cert = New-SelfSignedCertificate -Type Custom -Subject 'CN=Minora Test' -KeyUsage DigitalSignature `
    -CertStoreLocation Cert:\CurrentUser\My -FriendlyName 'Minora test signing' `
    -TextExtension @('2.5.29.37={text}1.3.6.1.5.5.7.3.3', '2.5.29.19={text}')
$pfx = Join-Path ([IO.Path]::GetTempPath()) 'minora-test.pfx'
Export-PfxCertificate -Cert $cert -FilePath $pfx -Password $pw | Out-Null
Import-PfxCertificate -FilePath $pfx -CertStoreLocation Cert:\LocalMachine\TrustedPeople -Password $pw | Out-Null
& $sdk.FullName sign /fd SHA256 /f $pfx /p minora-test $msix | Out-Host
if ($LASTEXITCODE) { Fail "signtool failed ($LASTEXITCODE)" }
Add-AppxPackage -Path $msix
$pkg = Get-AppxPackage -Name 'Minora.Test'
if (-not $pkg) { Fail 'the package did not install' }
}
$pfn = $pkg.PackageFamilyName
Write-Host "  installed $($pkg.PackageFullName)"
for ($i = 0; $i -lt 20 -and -not (Test-Path $alias); $i++) { Start-Sleep -Milliseconds 500 }
if (-not (Test-Path $alias)) { Fail "no app alias at $alias" }

# ---------------------------------------------------------------------------
Write-Host '2. the alias: a picture, and --open'
$env:MINORA_HOUR = '19'
Alias '--shot', "`"$repo\screenshot-msix-home.png`""
Remove-Item Env:\MINORA_HOUR
if ((Get-Item "$repo\screenshot-msix-home.png").Length -lt 10000) { Fail 'the packaged --shot picture looks empty' }
Remove-Item $key -Recurse -Force -ErrorAction SilentlyContinue
New-Item $key | Out-Null
Set-ItemProperty $key Sites0 'example.com'
Set-ItemProperty $key Browser 2 -Type DWord      # Edge
Set-ItemProperty $key Mode 0 -Type DWord
Kill-Edge
Alias '--open', '0'
Expect-Edge 'https://example.com' 'minora --open 0'
Kill-Edge

# ---------------------------------------------------------------------------
Write-Host '3. "when I sign in" switches the startup task on'
$p = Open-Window
Shot 'screenshot-msix-1-start'
Click $p 60 240                                    # edit the first moment
Click $p 420 276                                   # When I sign in
Start-Sleep -Seconds 5
Shot 'screenshot-msix-2-signin'
$st = SignInState
Write-Host "  startup task state: $st"
if ($st -ne 2) { Fail "the startup task is not on (state '$st')" }
Close-Window $p

Write-Host '4. the sign-in copy opens that moment'
Kill-Edge
Invoke-CommandInDesktopPackage -PackageFamilyName $pfn -AppId 'Minora' `
    -Command (Join-Path $pkg.InstallLocation 'MinoraStart.exe')
Expect-Edge 'https://example.com' 'MinoraStart.exe'
Kill-Edge

# ---------------------------------------------------------------------------
Write-Host '5. every day: a task that runs through the alias'
$p = Open-Window
Click $p 60 240
Click $p 420 326                                   # Every day at ...
Start-Sleep -Seconds 5
if (-not (TaskExists 'Minora\Moment 1')) { Fail 'no daily task in Task Scheduler' }
$xml = (& schtasks.exe /Query /TN 'Minora\Moment 1' /XML) -join "`n"
if ($xml -notlike '*WindowsApps\minora.exe*') { Fail "the task doesn't run the alias:`n$xml" }
$st = SignInState
Write-Host "  startup task state now: $st"
if ($st -eq 2) { Fail 'the startup task stayed on after the moment moved to every day' }
Kill-Edge
& schtasks.exe /Run /TN 'Minora\Moment 1' | Out-Host
Expect-Edge 'https://example.com' 'the daily task'
Kill-Edge
Click $p 420 226                                   # When I tap
Start-Sleep -Seconds 5
if (TaskExists 'Minora\Moment 1') { Fail 'the daily task was not removed' }
Shot 'screenshot-msix-3-done'
Close-Window $p

# ---------------------------------------------------------------------------
Write-Host '6. after the 3rd open, it asks for a rating (Store version only)'
# opens so far: --open 0 (step 2), the sign-in starter (4), the daily task (5)
$p = Open-Window
Shot 'screenshot-msix-4-rate'
Click $p 470 406                                   # Not now
Shot 'screenshot-msix-5-rate-gone'
Close-Window $p

Remove-AppxPackage -Package $pkg.PackageFullName
if ($FromStore) { Write-Host 'All tests passed on the published Store version.' }
else { Write-Host 'All Store package tests passed.' }
exit 0
