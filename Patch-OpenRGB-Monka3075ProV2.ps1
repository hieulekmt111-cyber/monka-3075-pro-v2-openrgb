#Requires -Version 5.1
<#
.SYNOPSIS
    Patches OpenRGB v1.1 (commit 8e16de27, Windows x64) to recognize the Monka 3075 Pro V2
    (USB 05AC:024F, MI_03 / UP=0xFF13) with its real 75% 81-key (6x16) layout instead of
    the 98-key Valkyrie VK99 Pro layout, and disables the false-positive Keychron detector.
.DESCRIPTION
    Works safely on BOTH:
      - Stock OpenRGB v1.1 (commit 8e16de27)
      - OpenRGB v1.1 already patched with LEOBOG Hi75C (0x9B) support (preserves Hi75C support!)
    Creates backups (OpenRGB.exe.bak and service_config\OpenRGB.json.bak) before modifying files.
#>

param(
    [string]$DryRunInputExe = "",
    [string]$DryRunOutputExe = ""
)

$ErrorActionPreference = "Stop"

$ExpectedOrigSha         = "E26AE71162795A8ABCFB90C05C1572A00BA06CA63B886ACA57392A0138963B1E"
$ExpectedHi75OnlySha     = "3A7CCA56FB746E61C2B826A592847436AA645484B7F3AB25098292ED287C5B1C"
$ExpectedMonkaOnlySha    = "1D932C0615BBE1DF84F490506D695E14D3E19B20071E9B236A08AE5F5DA7870D"
$ExpectedCombinedSha     = "4C3B0EDC3EBCAB52180877DA1B1BE57FCA977AB774BB0CB1848FC29059439727"

function Apply-MonkaPatchBytes {
    param([byte[]]$Bytes)

    function Read-Int32LE([byte[]]$b, [int]$o) { return [BitConverter]::ToInt32($b, $o) }
    function Read-UInt32LE([byte[]]$b, [int]$o) { return [BitConverter]::ToUInt32($b, $o) }
    function Read-UInt64LE([byte[]]$b, [int]$o) { return [BitConverter]::ToUInt64($b, $o) }
    function Write-Int32LE([byte[]]$b, [int]$o, [int]$v) {
        $tmp = [BitConverter]::GetBytes([int]$v)
        [Array]::Copy($tmp, 0, $b, $o, 4)
    }
    function Write-UInt32LE([byte[]]$b, [int]$o, [uint32]$v) {
        $tmp = [BitConverter]::GetBytes([uint32]$v)
        [Array]::Copy($tmp, 0, $b, $o, 4)
    }
    function Write-AsciiBytes([byte[]]$b, [int]$o, [string]$s, [int]$padLen) {
        $enc = [System.Text.Encoding]::ASCII.GetBytes($s)
        for ($i = 0; $i -lt $padLen; $i++) {
            $b[$o + $i] = if ($i -lt $enc.Length) { $enc[$i] } else { 0 }
        }
    }

    # 1. Verify original strings & constants before patching
    $sName   = [System.Text.Encoding]::ASCII.GetString($Bytes, 0x719300, 17)
    $sVendor = [System.Text.Encoding]::ASCII.GetString($Bytes, 0x7192D0, 8)
    $sDesc   = [System.Text.Encoding]::ASCII.GetString($Bytes, 0x7192E0, 24)
    if ($sName -ne "Valkyrie VK99 Pro" -or $sVendor -ne "Valkyrie" -or $sDesc -ne "Valkyrie Keyboard Device") {
        throw "Unexpected Valkyrie strings in binary; aborting."
    }
    if ((Read-UInt32LE $Bytes 0x7192C8) -ne 98) {
        throw "Unexpected zone_sizes[0] at 0x7192C8; aborting."
    }

    # Verify SetupZones matrix_width (22), resize (132), SIMD copy loop (4*128 + 16)
    $expSetup = [byte[]](0xC7,0x45,0xE8,0x06,0x00,0x00,0x00,0xC7,0x45,0xEC,0x16,0x00,0x00,0x00,0x4C,0x8D,0x44,0x24,0x34,0xBA,0x84,0x00,0x00,0x00)
    for ($i = 0; $i -lt $expSetup.Length; $i++) {
        if ($Bytes[0x3B72AC + $i] -ne $expSetup[$i]) { throw "Unexpected SetupZones opcode at 0x3B72AC+$i" }
    }
    $expLoop = [byte[]](0xB9,0x04,0x00,0x00,0x00)
    for ($i = 0; $i -lt $expLoop.Length; $i++) {
        if ($Bytes[0x3B72D1 + $i] -ne $expLoop[$i]) { throw "Unexpected copy loop opcode at 0x3B72D1+$i" }
    }
    $expTail = [byte[]](0x0F,0x10,0x07,0x0F,0x11,0x00)
    for ($i = 0; $i -lt $expTail.Length; $i++) {
        if ($Bytes[0x3B7332 + $i] -ne $expTail[$i]) { throw "Unexpected copy tail opcode at 0x3B7332+$i" }
    }

    # 2. Parse existing led_names[0..97] RIP-relative pointer RVAs from 0xD24B0
    $origNameRvas = @{}
    $pos = 0xD24B0
    for ($i = 0; $i -lt 98; $i++) {
        if ($Bytes[$pos] -ne 0x48 -or $Bytes[$pos+1] -ne 0x8B -or $Bytes[$pos+2] -ne 0x05 -or
            $Bytes[$pos+7] -ne 0x48 -or $Bytes[$pos+8] -ne 0x89 -or $Bytes[$pos+9] -ne 0x05) {
            throw "Unexpected led_names initializer opcode at 0x$($pos.ToString('X'))"
        }
        $disp = Read-Int32LE $Bytes ($pos + 3)
        $srcRva = ($pos + 7 + 0xC00) + $disp
        $srcOff = if ($srcRva -ge 0x900000) { $srcRva - 0x1800 } else { $srcRva - 0x1600 }
        $strVa  = Read-UInt64LE $Bytes $srcOff
        $strOff = [int](($strVa - [uint64]0x140000000) - 0x1600)
        $endOff = $strOff
        while ($Bytes[$endOff] -ne 0) { $endOff++ }
        $keyName = [System.Text.Encoding]::ASCII.GetString($Bytes, $strOff, $endOff - $strOff)
        $origNameRvas[$keyName] = $srcRva
        $pos += 14
    }
    # Add "Key: Home" pointer from .data (RVA 0x98BFA0) and verify target string
    $homeVa  = Read-UInt64LE $Bytes (0x98BFA0 - 0x1800)
    $homeOff = [int](($homeVa - [uint64]0x140000000) - 0x1600)
    if ([System.Text.Encoding]::ASCII.GetString($Bytes, $homeOff, 9) -ne "Key: Home") {
        throw "Unexpected string at Key: Home RVA 0x98BFA0"
    }
    $origNameRvas["Key: Home"] = 0x98BFA0

    # 3. Exact 81-key Monka 3075 Pro V2 layout (6x16 matrix, hardware keycodes verified via 04 F5)
    $monkaKeys = @(
        @(0x01, 'Key: Escape', 0, 0),
        @(0x02, 'Key: F1', 0, 2), @(0x03, 'Key: F2', 0, 3), @(0x04, 'Key: F3', 0, 4), @(0x05, 'Key: F4', 0, 5),
        @(0x06, 'Key: F5', 0, 6), @(0x07, 'Key: F6', 0, 7), @(0x08, 'Key: F7', 0, 8), @(0x09, 'Key: F8', 0, 9),
        @(0x0A, 'Key: F9', 0, 10), @(0x0B, 'Key: F10', 0, 11), @(0x0C, 'Key: F11', 0, 12), @(0x0D, 'Key: F12', 0, 13),

        @(0x13, 'Key: `', 1, 0), @(0x14, 'Key: 1', 1, 1), @(0x15, 'Key: 2', 1, 2), @(0x16, 'Key: 3', 1, 3),
        @(0x17, 'Key: 4', 1, 4), @(0x18, 'Key: 5', 1, 5), @(0x19, 'Key: 6', 1, 6), @(0x1A, 'Key: 7', 1, 7),
        @(0x1B, 'Key: 8', 1, 8), @(0x1C, 'Key: 9', 1, 9), @(0x1D, 'Key: 0', 1, 10), @(0x1E, 'Key: -', 1, 11),
        @(0x1F, 'Key: +', 1, 12), @(0x67, 'Key: Backspace', 1, 13), @(0x77, 'Key: Delete', 1, 15),

        @(0x25, 'Key: Tab', 2, 0), @(0x26, 'Key: Q', 2, 1), @(0x27, 'Key: W', 2, 2), @(0x28, 'Key: E', 2, 3),
        @(0x29, 'Key: R', 2, 4), @(0x2A, 'Key: T', 2, 5), @(0x2B, 'Key: Y', 2, 6), @(0x2C, 'Key: U', 2, 7),
        @(0x2D, 'Key: I', 2, 8), @(0x2E, 'Key: O', 2, 9), @(0x2F, 'Key: P', 2, 10), @(0x30, 'Key: [', 2, 11),
        @(0x31, 'Key: ]', 2, 12), @(0x43, 'Key: \', 2, 13), @(0x74, 'Key: Home', 2, 15),

        @(0x37, 'Key: Caps Lock', 3, 0), @(0x38, 'Key: A', 3, 1), @(0x39, 'Key: S', 3, 2), @(0x3A, 'Key: D', 3, 3),
        @(0x3B, 'Key: F', 3, 4), @(0x3C, 'Key: G', 3, 5), @(0x3D, 'Key: H', 3, 6), @(0x3E, 'Key: J', 3, 7),
        @(0x3F, 'Key: K', 3, 8), @(0x40, 'Key: L', 3, 9), @(0x41, 'Key: ;', 3, 10), @(0x42, "Key: '", 3, 11),
        @(0x55, 'Key: Enter', 3, 13), @(0x76, 'Key: Page Up', 3, 15),

        @(0x49, 'Key: Left Shift', 4, 0), @(0x4A, 'Key: Z', 4, 2), @(0x4B, 'Key: X', 4, 3), @(0x4C, 'Key: C', 4, 4),
        @(0x4D, 'Key: V', 4, 5), @(0x4E, 'Key: B', 4, 6), @(0x4F, 'Key: N', 4, 7), @(0x50, 'Key: M', 4, 8),
        @(0x51, 'Key: ,', 4, 9), @(0x52, 'Key: .', 4, 10), @(0x53, 'Key: /', 4, 11), @(0x54, 'Key: Right Shift', 4, 12),
        @(0x65, 'Key: Up Arrow', 4, 14), @(0x79, 'Key: Page Down', 4, 15),

        @(0x5B, 'Key: Left Control', 5, 0), @(0x5C, 'Key: Left Windows', 5, 1), @(0x5D, 'Key: Left Alt', 5, 2),
        @(0x5E, 'Key: Space', 5, 6), @(0x5F, 'Key: Right Alt', 5, 10), @(0x60, 'Key: Right Fn', 5, 11),
        @(0x62, 'Key: Right Control', 5, 12), @(0x63, 'Key: Left Arrow', 5, 13), @(0x64, 'Key: Down Arrow', 5, 14),
        @(0x66, 'Key: Right Arrow', 5, 15)
    )

    # 4. Apply strings, zone_sizes, SetupZones dimensions & copy loop
    Write-AsciiBytes $Bytes 0x719300 "Monka 3075 Pro V2" 18
    Write-AsciiBytes $Bytes 0x7192D0 "Monka" 9
    Write-AsciiBytes $Bytes 0x7192E0 "Monka Keyboard Device" 25
    Write-UInt32LE $Bytes 0x7192C8 81
    Write-UInt32LE $Bytes 0x3B72B6 16
    Write-UInt32LE $Bytes 0x3B72C0 96
    Write-UInt32LE $Bytes 0x3B72D2 3
    for ($i = 0; $i -lt 6; $i++) { $Bytes[0x3B7332 + $i] = 0x90 }

    # 5. Patch led_names[0..80]
    for ($idx = 0; $idx -lt 81; $idx++) {
        $kname = $monkaKeys[$idx][1]
        if (-not $origNameRvas.ContainsKey($kname)) { throw "Missing RVA for $kname" }
        $insOff = 0xD24B0 + $idx * 14
        $newDisp = [int]($origNameRvas[$kname] - ($insOff + 7 + 0xC00))
        Write-Int32LE $Bytes ($insOff + 3) $newDisp
    }

    # 6. Patch matrix_map[6][16] at 0x929C10
    $mat = New-Object uint32[] 96
    for ($i = 0; $i -lt 96; $i++) { $mat[$i] = [uint32]::MaxValue }
    for ($idx = 0; $idx -lt 81; $idx++) {
        $r = $monkaKeys[$idx][2]
        $c = $monkaKeys[$idx][3]
        $mat[$r * 16 + $c] = [uint32]$idx
    }
    for ($i = 0; $i -lt 96; $i++) {
        Write-UInt32LE $Bytes (0x929C10 + $i * 4) $mat[$i]
    }

    # 7. Patch key_code_99[0..97] in ValkyrieKeyboardController ctor (0x3B788A..):
    #    [0..80] = Monka 81 keycodes, [81..97] = 0x00 (unmapped padding preserving 8-packet HID framing)
    $off = 0x3B788A
    for ($i = 0; $i -lt 98; $i++) {
        $newKc = if ($i -lt 81) { [uint32]$monkaKeys[$i][0] } else { [uint32]0 }
        if ($Bytes[$off] -eq 0xC7 -and $Bytes[$off+1] -eq 0x41) {
            Write-UInt32LE $Bytes ($off + 3) $newKc
            $off += 7
        } elseif ($Bytes[$off] -eq 0xC7 -and $Bytes[$off+1] -eq 0x81) {
            Write-UInt32LE $Bytes ($off + 6) $newKc
            $off += 10
        } else {
            throw "Unexpected key_code_99 opcode at 0x$($off.ToString('X'))"
        }
    }

    return ,$Bytes
}

# Dry-run mode for non-admin testing on a copy
if ($DryRunInputExe -and $DryRunOutputExe) {
    $b = [System.IO.File]::ReadAllBytes($DryRunInputExe)
    $patched = Apply-MonkaPatchBytes $b
    [System.IO.File]::WriteAllBytes($DryRunOutputExe, $patched)
    $h = (Get-FileHash -Path $DryRunOutputExe -Algorithm SHA256).Hash
    Write-Output "DRYRUN_OK SHA256=$h"
    exit 0
}

# Self-elevate via standard Windows UAC
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "Requesting Administrator privileges to update C:\Program Files\OpenRGB..." -ForegroundColor Yellow
    $argList = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
    Start-Process -FilePath "powershell.exe" -ArgumentList $argList -Verb RunAs
    exit 0
}

$OpenRgbDir  = "C:\Program Files\OpenRGB"
$TargetExe   = Join-Path $OpenRgbDir "OpenRGB.exe"
$BackupExe   = Join-Path $OpenRgbDir "OpenRGB.exe.bak"
$ServiceCfg  = Join-Path $OpenRgbDir "service_config\OpenRGB.json"
$ServiceBak  = Join-Path $OpenRgbDir "service_config\OpenRGB.json.bak"
$ServiceLogs = Join-Path $OpenRgbDir "service_config\logs"

try {
    Write-Host "=== Monka 3075 Pro V2 (75%, 81-key) Patch for OpenRGB v1.1 (8e16de27) ===" -ForegroundColor Cyan
    if (-not (Test-Path $TargetExe)) { throw "OpenRGB.exe not found at $TargetExe" }

    $currentHash = (Get-FileHash -Path $TargetExe -Algorithm SHA256).Hash
    $alreadyPatched = ($currentHash -eq $ExpectedCombinedSha)
    if (-not $alreadyPatched) {
        $bytes = [System.IO.File]::ReadAllBytes($TargetExe)
        $sigName = [System.Text.Encoding]::ASCII.GetString($bytes, 0x719300, 17)
        if ($sigName -eq "Monka 3075 Pro V2") {
            $alreadyPatched = $true
        } elseif ($currentHash -notin @($ExpectedOrigSha, $ExpectedHi75OnlySha)) {
            throw "SHA-256 mismatch! Only OpenRGB v1.1 (8e16de27) stock or Hi75C-patched builds are supported. Current hash: $currentHash"
        }
    }

    if ($alreadyPatched) {
        Write-Host "OpenRGB.exe already has Monka 3075 Pro V2 support." -ForegroundColor Green
    } else {
        Write-Host "[1/6] Applying Monka 3075 Pro V2 (81-key 6x16) patch in memory..."
        $patchedBytes = Apply-MonkaPatchBytes $bytes

        if ($currentHash -eq $ExpectedOrigSha -and -not (Test-Path $BackupExe)) {
            Write-Host "[2/6] Backing up original executable -> $BackupExe ..."
            Copy-Item -Path $TargetExe -Destination $BackupExe -Force
        } else {
            Write-Host "[2/6] Preserving existing backup ($BackupExe)."
        }

        Write-Host "[3/6] Stopping OpenRGB GUI and Windows service..."
        $svc = Get-Service -Name "OpenRGB" -ErrorAction SilentlyContinue
        if ($svc -and $svc.Status -ne "Stopped") {
            Stop-Service -Name "OpenRGB" -Force
            $svc.WaitForStatus("Stopped", [TimeSpan]::FromSeconds(15))
        }
        Get-Process -Name "OpenRGB" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 1

        Write-Host "[4/6] Writing patched OpenRGB.exe..."
        [System.IO.File]::WriteAllBytes($TargetExe, $patchedBytes)
    }

    Write-Host "[5/6] Disabling false-positive 'Keychron Gaming Keyboard 1' detector in service_config\OpenRGB.json..."
    if (Test-Path $ServiceCfg) {
        if (-not (Test-Path $ServiceBak)) {
            Copy-Item -Path $ServiceCfg -Destination $ServiceBak -Force
        }
        $cfgText = [System.IO.File]::ReadAllText($ServiceCfg, [System.Text.Encoding]::UTF8)
        $updated = $cfgText -replace '"Keychron Gaming Keyboard 1"\s*:\s*true', '"Keychron Gaming Keyboard 1": false'
        if ($updated -ne $cfgText) {
            [System.IO.File]::WriteAllText($ServiceCfg, $updated, (New-Object System.Text.UTF8Encoding($false)))
            Write-Host "  Disabled 'Keychron Gaming Keyboard 1'." -ForegroundColor Green
        }
    }

    Write-Host "[6/6] Starting OpenRGB service and verifying detection..."
    $svc = Get-Service -Name "OpenRGB" -ErrorAction SilentlyContinue
    if ($svc) {
        if ($svc.Status -ne "Running") {
            Start-Service -Name "OpenRGB"
            $svc.WaitForStatus("Running", [TimeSpan]::FromSeconds(15))
        } else {
            Restart-Service -Name "OpenRGB" -Force
            $svc.WaitForStatus("Running", [TimeSpan]::FromSeconds(15))
        }
    }

    Start-Sleep -Seconds 4
    $latestLog = Get-ChildItem -Path $ServiceLogs -Filter "OpenRGB_*.log" -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($latestLog) {
        $hasMonka = Select-String -Path $latestLog.FullName -Pattern "Registering RGB controller Monka 3075 Pro V2" -ErrorAction SilentlyContinue
        if ($hasMonka) {
            Write-Host "SUCCESS! OpenRGB detected: Monka 3075 Pro V2 (75%, 81 keys)" -ForegroundColor Green
        } else {
            Write-Host "Warning: Monka 3075 Pro V2 not seen in $($latestLog.Name). Ensure keyboard is connected via Wired USB." -ForegroundColor Yellow
        }
    }

    Start-Process -FilePath "explorer.exe" -ArgumentList "`"$TargetExe`""
    Write-Host "`nDone! OpenRGB is ready." -ForegroundColor Green
}
catch {
    Write-Host "`nERROR: $($_.Exception.Message)" -ForegroundColor Red
}
finally {
    Write-Host ""
    Read-Host "Press Enter to close"
}
