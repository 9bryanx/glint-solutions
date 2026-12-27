# Glint Solutions

A tune-up tool for Windows 10 and 11 (64-bit): tweaks you can undo, app installs, removal of preinstalled apps, startup control and disk clean-up. One file, nothing to install.

## Run it

Double-click `Glint Solutions.exe` and choose **Yes** when Windows asks for permission. It needs administrator rights because it changes Windows settings.

This program is not code-signed yet, so Windows may show "Windows protected your PC". If you downloaded it from the official page, choose **More info**, then **Run anyway**. If you got it anywhere else, don't.

## Undo

Before applying, the app lists every change for you to confirm. It then makes a Windows restore point, turning System Protection on for the Windows drive if it was off. If one cannot be made, nothing is changed unless you say so. After applying, **Undo** reverses that batch, and **Activity > Undo all tweaks** reverses everything, and **Activity > System Restore** opens the Windows tool. System Restore may not cover NVIDIA settings, installed apps or cleaned-up files, so use the app's own undo for NVIDIA.

Before a tweak changes anything, its original values are saved in `%LOCALAPPDATA%\GlintSolutions\original-settings.json`. Switching the tweak off and applying puts them back. If a tweak was already on before you used the app, switching it off sets the Windows default. **Switch off any tweaks you don't want to keep before deleting that folder.**

These cannot be undone from the app: cleaned-up files, removed apps (reinstall them from the Microsoft Store) and deleted Recall snapshots.

## What it leaves alone

It does not turn off Defender, Windows Update or the firewall, and has no RAM or registry cleaner. It collects nothing and sends nothing. Installing or updating apps uses Microsoft's winget, which goes online.

## Animations

They follow **Animation effects** in Windows Settings (Accessibility > Visual effects). Turn that off and reopen the app to have none. They are also off on PCs without graphics acceleration.

## Change it

Everything is in `Glint.ps1`: name and data at the top, then the engine, the interface, and the code that joins them. To add a tweak, copy an entry in `$Tweaks`; undo needs no extra code. The NVIDIA page, with every option and what **Maximize FPS** picks, is in `$NvidiaSettings`. Then build the .exe with PowerShell 7 on Windows:

```
pwsh build/build.ps1
```

## Credits

NVIDIA settings use NVIDIA's NVAPI driver library, with setting IDs from its public header (MIT License): https://github.com/NVIDIA/nvapi. The two low latency IDs come from NVIDIA Profile Inspector: https://github.com/Orbmu2k/nvidiaProfileInspector

Several performance tweaks were chosen after reviewing Chris Titus Tech's WinUtil (MIT License): https://github.com/ChrisTitusTech/winutil
