# Blunder Game Control

One place to run game servers on a Windows PC at home. It shows what is up, who is connected and how much traffic each game uses, and it handles restarts, updates and backups.

It runs on your own PC. There is no account to create and nothing hosted by me. [How it works](docs/HOW-IT-WORKS.md) covers what it does under the hood, how it is secured and what it connects to.

![The main page: four game servers, who is connected, and the server rating](docs/images/main.png)

## What it does

- Install a server from a list of known games, then start, stop, restart and update it
- Traffic and players per game
- Scheduled backups that are opened and checked after they are written, with a health score and save size charts
- Scheduled game and PC restarts that can wait until nobody is playing
- See and change the restart and backup jobs already in Windows Task Scheduler
- A server rating and an estimate of how many players your PC can carry
- Edit supported games' server settings from BGC
- Discord alerts, if you add your own webhook
- A phone version you pair with a QR code

It knows Conan Exiles, Enshrouded, Palworld, V Rising, Valheim, VEIN and Windrose. You can add other Steam dedicated servers yourself.

![Backups: a health score, last backup and save size chart for each game](docs/images/backups.png)

<img src="docs/images/phone.png" width="280" alt="The phone version, showing each server with its controls">

*Pictures show the real app with made-up players and numbers.*

## What you need

- Windows 10 or 11, with Microsoft Edge
- Disk space for the servers themselves. Some are over 10 GB.

BGC can download SteamCMD, Valve's server installer, for you.

## Set it up

1. [Download the latest version](https://github.com/Kuldren-source/blunder-game-control/releases/latest/download/blunder-game-control.zip) and unzip it into a folder of its own, such as `C:\GameServers`.
2. Double-click `Start-Panel.bat`. Windows may warn you about a file from the internet. Choose More info, then Run anyway.
3. Press Add a server, pick your game, and choose "Make one for me". If it asks for SteamCMD, press Install it.
4. Press Start. BGC downloads that game's server from Steam, then runs it. This is the server your friends join, not the game itself. Give it time, since some are large.
5. In the cogwheel, pick a backup folder on another drive and turn on Start with Windows.

Friends outside your home also need the game's ports forwarded on your router to this PC. Each server's ports are shown next to its name.

## Updating

BGC tells you at the bottom of the page when a new version is out. Download it and unzip it over the old one. Your servers and settings stay, and BGC restarts itself within a minute.

Optional extras:

| File | What it turns on |
| --- | --- |
| `Enable-GameTraffic.bat` | Traffic per game. Needs administrator rights. |
| `Enable-PhoneAccess.bat` | The phone version, on your home network. |
| `Enable-Anywhere.bat` | The phone version from anywhere, through your own Tailscale account. |

## Your data

Your settings, player history, webhooks and paired phones are saved in the `Panel` folder on your PC. The `.gitignore` keeps them out of Git. Don't share that folder with anyone, because it can hold passwords and player addresses.

BGC contacts Steam and api.steamcmd.net for updates and game art, api.ipify.org to find your public address, Discord if you turn alerts on, and GitHub once a day to see if there is a new version.

## Taking it off

Quit it from the tray icon and delete its files. If you turned on extras, also remove the "Blunder Traffic" job in Task Scheduler, the "Blunder Game Control phone" rule in Windows Firewall, and Tailscale.

## Changes

Every version and its notes are in [CHANGELOG.md](CHANGELOG.md).

## Working on it

`Panel/panel.html` is built from the files in `src` with `python src/build.py`. Every push runs `test/Test-BGC.ps1` on a Windows machine, then installs and runs a real Valheim server.

---

If this saved you time, [I love coffee!](https://buymeacoffee.com/gdub)
