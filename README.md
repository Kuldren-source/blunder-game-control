# Blunder Game Control

One panel for running game servers on a Windows PC at home. It shows what is up, who is connected and how much traffic each game uses, and it handles restarts, updates and backups.

It runs on your own PC. There is no account to create and nothing hosted by me.

## What it does

- Start, stop, restart and update each server
- Traffic and players per game
- Scheduled backups that are checked after they are written
- Scheduled game and PC restarts
- Edit supported games' server settings from the panel
- Discord alerts, if you add your own webhook
- A phone version you pair with a QR code

It is set up around Conan Exiles, Enshrouded, Palworld, V Rising, Valheim, VEIN and Windrose, and you can add other Steam dedicated servers yourself.

## What you need

- Windows 10 or 11, with Microsoft Edge
- [SteamCMD](https://developer.valvesoftware.com/wiki/SteamCMD) in `C:\SteamCMD`, for updates

## Set it up

1. Download the zip from the latest [release](https://github.com/Kuldren-source/blunder-game-control/releases) and unzip it into a folder of its own, such as `C:\GameServers`.
2. Double-click `Start-Panel.bat`.
3. Use the cogwheel to add your servers and pick a backup folder.

Optional extras:

| File | What it turns on |
| --- | --- |
| `Enable-GameTraffic.bat` | Traffic per game. Needs administrator rights. |
| `Enable-PhoneAccess.bat` | The phone version, on your home network. |
| `Enable-Anywhere.bat` | The phone version from anywhere, through your own Tailscale account. |

## Your data

Your settings, player history, webhooks and paired phones are saved in the `Panel` folder on your PC. The `.gitignore` keeps them out of Git. Don't share that folder with anyone, because it can hold passwords and player addresses.

The panel contacts these services: Steam and api.steamcmd.net for updates and game art, api.ipify.org to find your public address, and Discord if you turn alerts on.

## Changes

Every version and its notes are in [CHANGELOG.md](CHANGELOG.md).

## Say thanks

If this saved you some time, you can [buy me a coffee](https://buymeacoffee.com/gdub).
