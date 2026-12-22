[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [string] $IpaPath = "$env:USERPROFILE\Downloads\SwissKnife.ipa",

    [switch] $CheckOnly,

    [switch] $UseIloader
)

$ErrorActionPreference = 'Stop'

function Stop-WithError([string] $Message) {
    Write-Error $Message
    exit 1
}

if (-not (Test-Path -LiteralPath $IpaPath -PathType Leaf)) {
    Stop-WithError "IPA not found: $IpaPath"
}

$ipaFile = Get-Item -LiteralPath $IpaPath
$ipa = $ipaFile.FullName
$ipaHash = Get-FileHash -LiteralPath $ipa -Algorithm SHA256

Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = [System.IO.Compression.ZipFile]::OpenRead($ipa)
try {
    $appInfo = @($zip.Entries | Where-Object {
        $_.FullName -match '^Payload/[^/]+\.app/Info\.plist$'
    })
    $appFiles = @($zip.Entries | Where-Object {
        $_.FullName -match '^Payload/[^/]+\.app/[^/]+$' -and $_.Length -gt 0
    })
    if ($appInfo.Count -ne 1) {
        Stop-WithError "Invalid IPA structure: Info.plist entries = $($appInfo.Count)"
    }
    if ($appFiles.Count -lt 1) {
        Stop-WithError 'Invalid IPA structure: Payload/*.app has no files.'
    }
}
finally {
    $zip.Dispose()
}

$altServerPath = 'C:\Program Files (x86)\AltServer\AltServer.exe'
if (-not (Test-Path -LiteralPath $altServerPath -PathType Leaf)) {
    Stop-WithError 'AltServer.exe was not found.'
}
$altServer = Get-Item -LiteralPath $altServerPath
$iloaderPath = Join-Path $env:LOCALAPPDATA 'iloader\iloader.exe'

$services = @(Get-Service -Name 'Apple Mobile Device Service', 'Bonjour Service' -ErrorAction SilentlyContinue |
    Select-Object Name, Status, StartType)
$missingServices = @('Apple Mobile Device Service', 'Bonjour Service' |
    Where-Object { $_ -notin $services.Name })

$iphone = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue |
    Where-Object { $_.FriendlyName -match 'Apple iPhone|Apple Mobile Device' })
if ($iphone.Count -eq 0) {
    Stop-WithError 'No iPhone was found in USB.'
}

$process = Get-Process -Name AltServer -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $process -and -not $CheckOnly) {
    Start-Process -FilePath $altServer.FullName | Out-Null
    Start-Sleep -Seconds 2
    $process = Get-Process -Name AltServer -ErrorAction SilentlyContinue | Select-Object -First 1
}

Write-Host "IPA: $ipa"
Write-Host "IPA size: $($ipaFile.Length) bytes"
Write-Host "IPA SHA-256: $($ipaHash.Hash)"
Write-Host "IPA structure: OK ($($appInfo[0].FullName))"
Write-Host "Apple USB devices: $($iphone.Count)"
Write-Host "AltServer: $($altServer.VersionInfo.ProductVersion); process: $(if ($process) { 'running' } else { 'not running (check only)' })"
if ($missingServices.Count -gt 0) {
    Write-Warning "Apple services not registered: $($missingServices -join ', '). Apple Devices may provide the driver without these legacy services."
}

if ($CheckOnly) {
    Write-Host 'Check-only mode: no installation was attempted.'
    exit 0
}

if ($UseIloader) {
    if (-not (Test-Path -LiteralPath $iloaderPath -PathType Leaf)) {
        Stop-WithError 'iloader.exe was not found. Install it with: winget install --id nabdev.iloader -e --skip-dependencies'
    }
    Start-Process -FilePath $iloaderPath | Out-Null
    Write-Host "iloader started. Select this validated IPA in iloader: $ipa"
    Write-Host 'Enter the Apple ID and any 2FA code only in iloader.'
    exit 0
}

Write-Warning 'AltServer for Windows has no documented IPA-install CLI. Running AltServer.exe --help starts its GUI.'
Write-Host 'Final step: hold Shift, click the AltServer tray icon, choose Sideload .ipa..., select the IPA, and enter Apple ID in AltServer.'
Write-Host 'This script never reads or stores an Apple ID password.'
exit 2
