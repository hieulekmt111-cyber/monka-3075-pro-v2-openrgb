#Requires -Version 5.1
<#
.SYNOPSIS
    Restores the original OpenRGB.exe and service_config\OpenRGB.json from backup.
#>

$ErrorActionPreference = "Stop"

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Start-Process -FilePath "powershell.exe" -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`"" -Verb RunAs
    exit 0
}

$OpenRgbDir = "C:\Program Files\OpenRGB"
$TargetExe  = Join-Path $OpenRgbDir "OpenRGB.exe"
$BackupExe  = Join-Path $OpenRgbDir "OpenRGB.exe.bak"
$ServiceCfg = Join-Path $OpenRgbDir "service_config\OpenRGB.json"
$ServiceBak = Join-Path $OpenRgbDir "service_config\OpenRGB.json.bak"

try {
    if (-not (Test-Path $BackupExe)) { throw "Backup not found: $BackupExe" }

    Write-Host "Stopping OpenRGB service and GUI..." -ForegroundColor Cyan
    $svc = Get-Service -Name "OpenRGB" -ErrorAction SilentlyContinue
    if ($svc -and $svc.Status -ne "Stopped") {
        Stop-Service -Name "OpenRGB" -Force
        $svc.WaitForStatus("Stopped", [TimeSpan]::FromSeconds(15))
    }
    Get-Process -Name "OpenRGB" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 1

    Write-Host "Restoring original OpenRGB.exe..." -ForegroundColor Cyan
    Copy-Item -Path $BackupExe -Destination $TargetExe -Force
    if (Test-Path $ServiceBak) {
        Copy-Item -Path $ServiceBak -Destination $ServiceCfg -Force
    }

    if ($svc) {
        Start-Service -Name "OpenRGB"
        $svc.WaitForStatus("Running", [TimeSpan]::FromSeconds(15))
    }
    Start-Process -FilePath "explorer.exe" -ArgumentList "`"$TargetExe`""
    Write-Host "Original OpenRGB restored successfully!" -ForegroundColor Green
}
catch {
    Write-Host "ERROR: $($_.Exception.Message)" -ForegroundColor Red
}
finally {
    Write-Host ""
    Read-Host "Press Enter to close"
}
