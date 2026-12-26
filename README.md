# Monka 3075 Pro V2 (75%, 81-Key) Support for OpenRGB

Fixes **OpenRGB** so the **Monka 3075 Pro V2** mechanical keyboard (`USB 05AC:024F`, SONiX controller) is recognized as **`Monka 3075 Pro V2`** with its true **75% 81-key (`6×16`)** layout instead of the 98-key `Valkyrie VK99 Pro` (`6×22` with Numpad), and disables the duplicate false-positive `Keychron Gaming Keyboard 1` entry.

## Hardware Details (Verified on Windows 11)

| Property | Value |
| --- | --- |
| Device | Monka 3075 Pro V2 (75% ANSI, 81 keys + TFT screen) |
| USB VID:PID | `0x05AC:0x024F` (`SONiX` / `Gaming Keyboard`) |
| RGB HID Interface | Interface 3 (`MI_03`), Usage Page `0xFF13`, Usage `0x0001`, 65-byte Feature Report |
| LCD HID Interface | Interface 2 (`MI_02`), Usage Page `0xFF68`, Usage `0x0061`, 4097-byte Output Report |
| Direct RGB Protocol | SONiX `04 20 .. 08` init → 8 × 64-byte `[key_code, R, G, B]` packets → `04 02` commit |
| Keycode Verification | Confirmed all 81 active hardware LED codes directly via read-only `04 F5` table dump (`0x01–0x0D`, `0x13–0x1F`, `0x25–0x31`, `0x37–0x43`, `0x49–0x55`, `0x5B–0x60`, `0x62–0x67`, `0x74`, `0x76`, `0x77`, `0x79`) |
| Right Column (top → bottom) | `Delete` (`0x77`), `Home` (`0x74`), `Page Up` (`0x76`), `Page Down` (`0x79`) |

> **Why this is not merged directly over `Valkyrie VK99 Pro` upstream:** Both Valkyrie VK99 Pro (98-key) and Monka 3075 Pro V2 (81-key) expose the exact same USB VID:PID (`05AC:024F`) and HID interface (`MI_03`, `0xFF13:0x0001`) without a firmware model-ID check in OpenRGB's `ValkyrieKeyboardController`. Overwriting it upstream would break Valkyrie VK99 Pro users unless OpenRGB adds a distinguishing probe or user-selectable layout.

## 1. Quick Local Patch for OpenRGB v1.1 (`8e16de27`, Windows x64)

Works cleanly on **stock OpenRGB v1.1 (`8e16de27`)** and is also **100% compatible if you already applied [`leobog-hi75c-openrgb`](https://github.com/hieulekmt111-cyber/leobog-hi75c-openrgb)** (preserves LEOBOG Hi75C `0x9B` support!):

1. Download this repository.
2. Double-click **`Install-Monka3075ProV2-OpenRGB.bat`** and accept the Administrator prompt.
   - Verifies SHA-256 and exact instruction bytes before patching.
   - Backs up your original `OpenRGB.exe` → `OpenRGB.exe.bak` and `service_config\OpenRGB.json` → `OpenRGB.json.bak`.
   - Patches `Valkyrie VK99 Pro` (98-key `6×22`) → **`Monka 3075 Pro V2`** (81-key `6×16`, vendor `Monka`).
   - Disables the false-positive `"Keychron Gaming Keyboard 1"` detector (`05AC:024F` `MI_00`).
   - Restarts the OpenRGB Windows service and relaunches OpenRGB.
3. To revert to the original executable and config at any time, run **`Restore-Original-OpenRGB.bat`**.

> **Tip:** If you previously added `Valkyrie VK99 Pro` to an OpenRGB **Visual Map** layout, remove the old `Valkyrie VK99 Pro` entry and re-add **`Monka 3075 Pro V2`** (81 keys).

## 2. Source Patch (for building OpenRGB from source)

Apply [`openrgb-monka-3075-pro-v2.patch`](openrgb-monka-3075-pro-v2.patch) to [`CalcProgrammer1/OpenRGB`](https://gitlab.com/CalcProgrammer1/OpenRGB):

```bash
git apply openrgb-monka-3075-pro-v2.patch
```

## License

Released under `GPL-2.0-or-later` matching OpenRGB.
