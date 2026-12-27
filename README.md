# Blunder Game Control

One place to run game servers on a Windows PC at home. It shows what is up, who is connected and how much traffic each game uses, and it handles restarts, updates and backups.

It runs on your own PC. There is no account to create and nothing hosted by me. [How it works](docs/HOW-IT-WORKS.md) covers what it does under the hood, how it is secured and what it connects to.

![The main page: four game servers, who is connected, and the server rating](docs/images/main.jpg)

## What it does

- Install a server from a list of known games, on the drive you pick, then start, stop, restart and update it
- Move one server or all of them to another folder or drive
- Traffic and players per game
- Scheduled backups that are opened and checked after they are written, with a health score and save size charts
- Scheduled game and PC restarts that can wait until nobody is playing
- See and change the restart and backup jobs already in Windows Task Scheduler
- A server rating and an estimate of how many players your PC can carry
- Edit supported games' server settings from BGC
- Discord alerts, if you add your own webhook
- A phone version you pair with a QR code

It knows Conan Exiles, Enshrouded, Palworld, V Rising, Valheim, VEIN and Windrose. You can add other Steam dedicated servers yourself.

![Backups: a health score, last backup and save size chart for each game](docs/images/backups.jpg)

<img src="docs/images/phone.jpg" width="280" alt="The phone version, showing each server with its controls">

*Pictures show the real app with made-up players and numbers.*

## What you need

- Windows 10 or 11, with Microsoft Edge
- Disk space for the servers themselves. Some are over 10 GB.

## Install it

1. [Download BlunderGameControl-Setup.exe](https://github.com/Kuldren-source/blunder-game-control/releases/latest/download/BlunderGameControl-Setup.exe) and run it. Windows will warn you, because the file isn't signed. Choose More info, then Run anyway.
2. Pick the drive and folder for your game servers, such as `D:\GameServers`. Setup suggests the drive with the most room.
3. Choose whether you want a desktop icon and whether BGC starts with Windows, then let it finish. It gets SteamCMD, Valve's server installer, for you.

You don't need administrator rights. BGC itself goes in your user folder, and your servers go where you picked.

## Add your first server

1. Press Add a server and pick your game. Everything else fills in. Change "Install in" if this one belongs on another drive.
2. Press Add server, then Start. BGC downloads that game's server from Steam and runs it. This is the server your friends join, not the game itself. Some are large, so give it time.
3. Set its name and password from the cogwheel in its row. Valheim is different: its name and password are in the launch options when you add it, so change those before you start.
4. Forward the game's ports on your router to this PC if friends join from outside your home. The ports are shown next to each server.

![Adding a server: pick a game and a drive, and the rest fills in](docs/images/add.jpg)

## Move your servers

Need the space back, or got a new drive?

- **All of them:** cogwheel, App, "Move or change it".
- **Just one:** the cogwheel in its row, Server options, "Move to another folder".

BGC closes the server so it saves, copies it, checks the copy, updates its settings and firewall rules, and starts it again if it was running. The old copy is only removed after the new one checks out. If anything goes wrong, the server stays where it was.

## Updating BGC

BGC tells you at the bottom of the page when a new version is out. Download the new Setup and run it over the old one. Your servers, settings and folder stay as they are.

## Without the installer

[Download the zip](https://github.com/Kuldren-source/blunder-game-control/releases/latest/download/blunder-game-control.zip), unzip it into a folder of its own and double-click `Start-Panel.bat`. New servers go in that same folder until you change it in the App tab. To update, unzip the new version over the old one.

## Optional extras

Turn these on from inside BGC, or run the file yourself.

| File | What it turns on |
| --- | --- |
| `Enable-GameTraffic.bat` | Traffic per game. Needs administrator rights. |
| `Enable-PhoneAccess.bat` | The phone version, on your home network. |
| `Enable-Anywhere.bat` | The phone version from anywhere, through your own Tailscale account. |

## Your data

Your settings, player history, webhooks and paired phones are saved in the `Panel` folder on your PC. The `.gitignore` keeps them out of Git. Don't share that folder with anyone, because it can hold passwords and player addresses.

BGC contacts Steam and api.steamcmd.net for updates and game art, api.ipify.org to find your public address, Discord if you turn alerts on, and GitHub once a day to see if there is a new version.

## Taking it off

Uninstall it from Installed apps in Windows Settings. Your game servers and backups are never deleted. It asks before removing your settings, or the extras you turned on.

If you used the zip, quit BGC from the tray icon and delete its files. If you turned on extras, also remove the "Blunder Traffic" job in Task Scheduler, the "Blunder Game Control phone" rule in Windows Firewall, and Tailscale.

## Changes

Every version and its notes are in [CHANGELOG.md](CHANGELOG.md).

## Working on it

`Panel/panel.html` is built from the files in `src` with `python src/build.py`. `installer/setup.iss` is the installer, made with [Inno Setup](https://jrsoftware.org/isinfo.php). Every push builds it, installs and uninstalls it on a Windows machine, tries each feature, then installs and runs a real Valheim server.

---

If this saved you time, [I love coffee!](https://buymeacoffee.com/gdub)
