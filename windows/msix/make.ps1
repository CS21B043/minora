# Builds Minora's Microsoft Store package (MSIX) from windows/Minora.exe.
# Runs on Windows with the Windows 10/11 SDK (makepri, makeappx), as the
# GitHub windows-latest runner has. The package is left unsigned: the
# Microsoft Store signs it. For a local test install, sign it yourself
# (tests/smoke-msix.ps1 shows how).
#
#   windows\msix\make.ps1 [-Name ...] [-Publisher ...] [-PublisherDisplayName ...]
#                         [-Version 1.1.0.0] [-Out windows\Minora.msix]
#
# Name, Publisher and PublisherDisplayName must match Partner Center's
# Product identity page for a Store upload; the defaults are for testing.
param(
    [string]$Name = 'Minora.Test',
    [string]$Publisher = 'CN=Minora Test',
    [string]$PublisherDisplayName = 'Minora',
    [string]$Version = '1.1.0.0',
    [string]$Out = "$PSScriptRoot\..\Minora.msix"
)
$ErrorActionPreference = 'Stop'

$sdk = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\10.*\x64\makeappx.exe" |
    Sort-Object FullName | Select-Object -Last 1
if (-not $sdk) { throw 'Windows SDK (makeappx.exe) not found' }
$bin = $sdk.DirectoryName
Write-Host "SDK tools: $bin"

$stage = Join-Path ([IO.Path]::GetTempPath()) 'minora-msix'
Remove-Item $stage -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory $stage | Out-Null
Copy-Item "$PSScriptRoot\..\Minora.exe" $stage
Copy-Item "$PSScriptRoot\..\MinoraStart.exe" $stage                # the sign-in starter (start.asm)
Copy-Item "$PSScriptRoot\Assets" "$stage\Assets" -Recurse
Copy-Item "$PSScriptRoot\..\..\LICENSE", "$PSScriptRoot\..\..\NOTICE" $stage

$manifest = Get-Content "$PSScriptRoot\AppxManifest.xml" -Raw
$manifest = $manifest.Replace('@NAME@', $Name).Replace('@PUBLISHER@', $Publisher)
$manifest = $manifest.Replace('@PUBLISHER_DISPLAY@', $PublisherDisplayName).Replace('@VERSION@', $Version)
[IO.File]::WriteAllText("$stage\AppxManifest.xml", $manifest, (New-Object Text.UTF8Encoding $false))

# resources.pri: lets Windows pick the right size of each image
Push-Location $stage
& "$bin\makepri.exe" createconfig /cf priconfig.xml /dq en-US /pv 10.0.0 /o | Out-Null
if ($LASTEXITCODE) { throw "makepri createconfig failed ($LASTEXITCODE)" }
& "$bin\makepri.exe" new /pr . /cf priconfig.xml /mn AppxManifest.xml /of resources.pri /o | Out-Null
if ($LASTEXITCODE) { throw "makepri new failed ($LASTEXITCODE)" }
Remove-Item priconfig.xml
Pop-Location

& "$bin\makeappx.exe" pack /d $stage /p $Out /o | Out-Null
if ($LASTEXITCODE) { throw "makeappx failed ($LASTEXITCODE)" }
Get-Item $Out | ForEach-Object { Write-Host "$($_.FullName): $($_.Length) bytes" }
exit 0
