<#
.SYNOPSIS
    Downloads and launches the official Microsoft-signed VB-Audio Virtual Cable
    installer so Windows exposes a real virtual microphone ("CABLE Output") for
    WifiCam Studio to feed into Google Meet, Teams, Zoom, Discord, and OBS.
    Automatically skips download & install only if active VB-Audio Virtual Cable
    endpoints ("CABLE Input" render and "CABLE Output" capture) exist in Windows.
#>
param(
    [switch]$Force
)

$ErrorActionPreference = "Stop"

# Windows Core Audio DeviceState flags (MMDevice API)
$DEVICE_STATE_ACTIVE   = 1
$DEVICE_STATE_DISABLED = 2

# Property keys used by Windows MMDevices for endpoint description & adapter name
$PKEY_DEVICE_DESC    = "{a45c254e-df1c-4efd-8020-67d146a850e0},2"
$PKEY_ADAPTER_NAME   = "{b3f8fa53-0004-438e-9003-51a46e139bfc},6"

function Get-VbCableEndpointStatus {
    param(
        [Parameter(Mandatory = $true)][ValidateSet("Render", "Capture")][string]$Direction,
        [Parameter(Mandatory = $true)][string]$ExpectedEndpoint
    )

    $root = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\$Direction"
    $result = [pscustomobject]@{
        HasActive   = $false
        HasDisabled = $false
    }

    if (-not (Test-Path $root)) {
        return $result
    }

    foreach ($key in (Get-ChildItem -Path $root -ErrorAction SilentlyContinue)) {
        $propsPath = Join-Path $key.PSPath "Properties"
        if (-not (Test-Path $propsPath)) {
            continue
        }

        $props = Get-ItemProperty -Path $propsPath -ErrorAction SilentlyContinue
        if (-not $props) {
            continue
        }

        $desc = [string]$props.$PKEY_DEVICE_DESC
        $adapter = [string]$props.$PKEY_ADAPTER_NAME
        if (-not $desc -and -not $adapter) {
            continue
        }

        # Ignore VB-Cable's secondary 16-channel endpoint (matches wasapi_sink.rs).
        if ($desc -match "16\s*ch") {
            continue
        }

        # Match VB-Audio Virtual Cable adapter directly (survives user-renamed endpoints
        # in mmsys.cpl) or generic VB-Audio adapter paired with the expected endpoint name
        # (avoids false positives on VoiceMeeter adapters).
        $isExactVbCableAdapter = $adapter -match "VB-Audio Virtual Cable|VBCABLE|Virtual Audio Cable"
        $isNamedVbEndpoint = ($adapter -match "VB-Audio") -and ($desc -match [regex]::Escape($ExpectedEndpoint))
        if (-not ($isExactVbCableAdapter -or $isNamedVbEndpoint)) {
            continue
        }

        $state = (Get-ItemProperty -Path $key.PSPath -Name "DeviceState" -ErrorAction SilentlyContinue).DeviceState
        if ($state -eq $DEVICE_STATE_ACTIVE) {
            $result.HasActive = $true
        }
        elseif ($state -eq $DEVICE_STATE_DISABLED) {
            $result.HasDisabled = $true
        }
    }

    return $result
}

if (-not $Force) {
    $renderStatus = Get-VbCableEndpointStatus -Direction "Render" -ExpectedEndpoint "CABLE Input"
    $captureStatus = Get-VbCableEndpointStatus -Direction "Capture" -ExpectedEndpoint "CABLE Output"

    if ($renderStatus.HasActive -and $captureStatus.HasActive) {
        Write-Host "VB-Audio Virtual Cable is already installed and active - skipping download." -ForegroundColor Green
        exit 0
    }

    if ($renderStatus.HasDisabled -or $captureStatus.HasDisabled) {
        Write-Host "VB-Audio Virtual Cable is installed, but its audio endpoint is DISABLED in Windows Sound Settings." -ForegroundColor Yellow
        Write-Host "Opening Windows Sound Settings (mmsys.cpl) - right-click and Enable 'CABLE Input' (Playback) and 'CABLE Output' (Recording)." -ForegroundColor Yellow
        Write-Host "Skipping VBCABLE_Setup_x64.exe (which shows 'Remove Driver' while already installed). Re-run with -Force to launch the driver setup anyway." -ForegroundColor Yellow
        try {
            Start-Process -FilePath "control.exe" -ArgumentList "mmsys.cpl"
        }
        catch {
            # Ignore if headless / non-interactive session cannot open Control Panel.
        }
        exit 0
    }
    elseif (Test-Path "HKLM:\SYSTEM\CurrentControlSet\Services\VBAudioVACMME") {
        Write-Host "Detected stale VBAudioVACMME service key with no active VB-Cable audio endpoints - proceeding with clean driver setup." -ForegroundColor Cyan
    }
}

$Url = "https://download.vb-audio.com/Download_CABLE/VBCABLE_Driver_Pack45.zip"
$WorkDir = Join-Path $env:TEMP "WifiCam-VBCable"
$ZipPath = Join-Path $WorkDir "VBCABLE_Driver_Pack45.zip"

New-Item -ItemType Directory -Force -Path $WorkDir | Out-Null

Write-Host "Downloading official signed VB-Audio Virtual Cable driver pack..." -ForegroundColor Cyan
Invoke-WebRequest -Uri $Url -OutFile $ZipPath -UseBasicParsing

Write-Host "Extracting driver archive..." -ForegroundColor Cyan
Expand-Archive -Path $ZipPath -DestinationPath $WorkDir -Force

$SetupExe = Join-Path $WorkDir "VBCABLE_Setup_x64.exe"
if (-not (Test-Path $SetupExe)) {
    throw "Could not find VBCABLE_Setup_x64.exe in $WorkDir"
}

Write-Host "Launching elevated VB-Cable installer (click 'Install Driver' in the window)..." -ForegroundColor Green
Start-Process -FilePath $SetupExe -Verb RunAs -Wait
Write-Host "Done! Restart or click 'Refresh' in WifiCam Studio, then select 'CABLE Output (VB-Audio Virtual Cable)' as your microphone in Meet/Teams/Zoom." -ForegroundColor Green
