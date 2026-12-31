# Explosiovania-VR-motion-controls-mod

A VR mod with motion controls for Explosiovania

This is an unofficial mod for [Explosiovania](https://store.steampowered.com/app/3737610/) by White Eye. It is not affiliated with or endorsed by the developer. You need your own copy of the game.

## Features

- Stereo view and head tracking
- The game's skeleton hands on your controllers, with hand-aimed hook and fireballs
- Climb ledges by grabbing them, and pull levers by hand
- In-headset menu pointing, health display and captions
- VR settings panel: smooth or snap turning, turn speed, speed wind, head bob, health position

## Requirements

- Windows and the Steam version of Explosiovania (made for version **1.0.18**; updates may break parts of it)
- SteamVR
- A VR headset with motion controllers. **Only tested on PSVR2.** Other headsets are untested.

## Install

1. Download this repository (**Code > Download ZIP**) and extract it.
2. Open PowerShell in the extracted folder and run:

   ```powershell
   powershell -ExecutionPolicy Bypass -File .\install.ps1
   ```

   If the game is not found, add `-GamePath "D:\SteamLibrary\steamapps\common\Explosiovania"`.
3. Start SteamVR, put the headset on, then press **Play** in Steam.

The installer adds an `explosiovania_vr` folder and an `override.cfg` file to the game folder. It does not change any game files. The mod uses your normal saves; back up `%APPDATA%\Godot\app_userdata\Explosiovania` if you want to be safe.

To update, download the new version and run the installer again.

### Manual install

1. Copy the `explosiovania_vr` folder into the game folder (in Steam: right-click the game > **Manage > Browse local files**).
2. Create `override.cfg` next to `Explosiovania.exe`, replacing the path with the full path to your game folder, using forward slashes:

   ```ini
   [xr]
   openxr/enabled=true
   openxr/startup_alert=false
   shaders/enabled=true

   [rendering]
   rendering_device/driver.windows="vulkan"

   [autoload]
   ExplosiovaniaVR="*C:/Program Files (x86)/Steam/steamapps/common/Explosiovania/explosiovania_vr/explosiovania_vr.gd"
   ```

## Controls

Button names are for the PSVR2 Sense controllers. Abilities work once you have unlocked them in the game.

| Input | Action |
|---|---|
| Left stick | Move |
| Right stick left / right | Turn |
| Left stick click, or right stick down | Slide |
| Right stick click (quick) | Pause menu |
| Right stick click (hold) | Map |
| Cross | Jump |
| Circle | Interact |
| Square | Bomb: throw / detonate |
| Triangle | Rewind |
| Right trigger | Fireball (aim with your right hand) |
| Left trigger | Grappling hook (aim with your left hand) |
| Grip near a ledge | Hang on; pull your hand down to climb up |
| Grip near a lever | Pull the lever |
| Point and trigger | Click in menus |
| Stick up / down of the pointing hand | Scroll in menus |

The Options button does not reach the game through SteamVR, which is why pause is on the right stick.

The VR settings panel appears to the right of the game screen when you are in a menu or paused. It also has **Recentre view**.

Keyboard shortcuts: **F8** recentre, **F9** show or hide the flat screen panel, **F10** show or hide hands.

## Playing without VR

Add `--xr-mode off` to the game's launch options in Steam (**Properties > Launch Options**). Remove it to return to VR.

## Uninstall

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1 -Uninstall
```

Or delete `override.cfg` and the `explosiovania_vr` folder from the game folder.

## Troubleshooting

- **The window title says "VR DID NOT START":** start SteamVR, turn the headset on and launch the game again. VR is only checked at launch.
- **Logs:** the mod's lines start with `[VR]` in `%APPDATA%\Godot\app_userdata\Explosiovania\logs`.

## License

Copyright (C) 2026 GabFP

This mod is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, either version 3 of the License, or (at your option) any later version. It is distributed without any warranty. See [LICENSE](LICENSE) for details.

The license covers only the mod's code. Explosiovania and its assets belong to their owners.
