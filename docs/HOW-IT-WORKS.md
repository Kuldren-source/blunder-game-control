# How it works

Blunder Game Control (BGC) is a set of Windows PowerShell 5.1 scripts and two web pages. The app has no compiled program, no service, no database and no framework. The only .exe is the installer, which copies these same files. Everything it does is in the `Panel` folder, in plain text you can read before you run it.

## The pieces

```mermaid
flowchart LR
  W[BGC window] -->|localhost:8787| P[Blunder-Panel.ps1]
  F[Paired phone] -->|port 8788| P
  T[Tray icon] -->|keeps running| P
  P -->|starts when needed| H[Helper scripts]
  H --> S[SteamCMD]
  H --> G[Game servers]
  H --> B[Backups]
  C[Panel-Traffic.ps1] -->|traffic.json| P
```

| File | Job |
| --- | --- |
| `Blunder-Panel.ps1` | The main process. A small web server with one loop that reads the state of the PC and answers the page. |
| `Panel-Tray.ps1` | The tray icon. Starts the main process again if it stops, or if it has not checked in for 60 seconds. |
| `Panel-Action.ps1` | Start, stop, restart, update, or save settings for one server. |
| `Panel-Backup.ps1`, `Panel-Scan.ps1` | Make and check backups, and list the ones you have. |
| `Panel-Move.ps1`, `Panel-Firewall.ps1` | Move servers to another folder, and point their firewall rules at it. |
| `Panel-Updates.ps1` | Asks Steam for the newest build of each server. |
| `Panel-Traffic.ps1` | Counts traffic per game. Optional, needs administrator rights. |
| `Panel-Tasks.ps1` | Reads and changes the related jobs in Windows Task Scheduler. |
| `Panel-Reboot.ps1` | Closes the games, then restarts the PC. |
| `Panel-Bench.ps1` | Measures the PC for its rating. |
| `Panel-Common.ps1` | Code the others share, such as closing games and saving files safely. |

Slow work always runs in a separate helper process. If SteamCMD or a cloud backup drive hangs, the page keeps working.

## Where things go

| What | Where |
| --- | --- |
| BGC and its settings | `%LocalAppData%\Programs\BlunderGameControl`, or wherever you unzipped it |
| Game servers | The folder you picked, one subfolder per game |
| Backups | A `Backups` folder in there, until you pick another place |
| SteamCMD | `C:\SteamCMD` |

The installer runs without administrator rights and changes nothing outside those folders, your shortcuts and its own entry in Installed apps.

## Installing a server

You pick a game, and `games.json` fills in its Steam app ID, program, launch options, ports, save folders and settings files. BGC then writes a start script, `Start-<Game>.bat`, that repeats four steps:

1. Run SteamCMD with an anonymous login: `+force_install_dir <folder> +app_update <id> validate`. This downloads the server the first time and updates it after that.
2. Start the server and wait.
3. If the server exits or crashes, wait 10 seconds.
4. Go back to step 1.

It is an ordinary batch file. You can run it without BGC, edit it, or point BGC at one you already have.

This installs the dedicated server, not the game you play. SteamCMD comes from Valve's own address, and BGC checks that it is signed by Valve before running it.

## Stopping and restarting

Killing a game server loses whatever it has not saved. So BGC:

1. Ends the start script first, so it cannot bring the server straight back.
2. Attaches to the server's console and sends Ctrl+C, the same as pressing it in that window. Most servers save and exit when they get it.
3. Waits up to 40 seconds.
4. Ends the server by force only if it is still running.

A server that ignores Ctrl+C still gets the forced stop, so keep its own autosave on.

## Moving a server

1. Check the new folder: a built-in drive, not a Windows folder, not inside the server's own folder, and with enough room.
2. Check the old folder. If it holds anything besides that one server, BGC refuses to move it.
3. Close the server the clean way described above.
4. On the same drive, rename the folder, which is instant. To another drive, copy it to a temporary name with robocopy, then compare the number of files and the total size with the original.
5. Move the start script, and update every path in it and in BGC's settings.
6. Remove the old copy, then start the server if it was running.
7. If Windows Firewall has rules for programs in the old folder, point them at the new one. Windows asks for permission. No new rules are added.

If a step fails before the settings are saved, the server goes back to its old folder and starts again. If the PC loses power during a copy, the original is untouched, and the half copy is replaced on the next try.

A start script you wrote yourself is replaced by a short one that calls the new copy, in case something else uses it. Shortcuts or scheduled jobs of your own that use the old folder need changing by hand.

## Updates

BGC compares the build number in Steam's local file, `steamapps/appmanifest_<id>.acf`, with the newest public build that SteamCMD reports. If SteamCMD gives no answer, it asks api.steamcmd.net, a public copy of the same data. The Update button closes the server, runs SteamCMD, and starts the server again if it was running.

## Backups

1. Copy the save folders to a temporary folder. The game can keep running.
2. Zip the copy and move it to your backup folder.
3. Open the finished zip, read every file in it, and compare the number of files and the total size with what was copied.
4. Delete the oldest backups only after that check passes.

The health score is out of 100: 40 points for how recent the last backup is, 30 for a clean check, 15 for having as many copies as you asked to keep, and 15 for a normal size. A backup much smaller than the ones before it cannot score above 60.

A file that a game has locked can be skipped. BGC says so when it happens and lowers the score. There is no restore button yet: stop the server, unzip the backup, and put the files back.

## Traffic and players

Windows reports every network send and receive through a built-in event source, Microsoft-Windows-Kernel-Network. `Panel-Traffic.ps1` listens to it and adds up bytes by process and remote address. It sees sizes, addresses and process IDs. It never sees what is inside the traffic.

Reading those events needs administrator rights, so it is a separate job you turn on with `Enable-GameTraffic.bat`. That job runs from its own copy in `C:\Program Files\BlunderPanel`, where a program without administrator rights cannot change it.

Player counts come from the server's Steam query port when it has one, and from live connections when it does not. Names come from the game's log. A player whose name cannot be matched shows as an address only.

## Rating and capacity

The rating is 35% CPU, 30% memory, 20% upload speed and 15% disk write speed. CPU clock and write speed are measured on your PC. Upload speed is the number you enter. Until you do, BGC goes by your network card and caps that part at 75.

Capacity works out how many players fit in 80% of the CPU, 85% of the memory and 70% of the upload, with 10% of the disk left free. It starts from rough estimates for each game and replaces them with your own numbers as people play. Treat it as a guide, not a promise.

## Security

**The main page** listens on `localhost` only, so other devices cannot reach it. Every change needs a random token that is made when BGC starts and is only given to that page.

**The phone page** is a separate, smaller page on port 8788, and it is off until you run `Enable-PhoneAccess.bat`. That adds one Windows Firewall rule, which lets in private network addresses only.

- Pairing uses an 8-character code that works once, for 10 minutes, and stops after 8 wrong tries.
- Each phone then gets its own random 256-bit key. BGC stores only a SHA-256 hash of it. You can remove one phone or all of them.
- The phone never receives passwords, server settings or player addresses.
- A paired phone can start, stop, restart, update and back up your servers. One switch in the Phone tab makes phones view-only.
- On your home network this page is plain HTTP. Someone already on your network could read that traffic.

**From anywhere** uses Tailscale Funnel on your own free Tailscale account. The connection is encrypted with HTTPS between the phone and your PC, and no router port is opened for it. It does put the phone page on the internet, where unpaired visitors are refused. The main page is never shared.

**Things to know before you run it**

- The installer and scripts are not signed, so Windows warns you the first time. The scripts start with `-ExecutionPolicy Bypass`, which applies to that one process and does not change your PC's setting.
- Server passwords and Discord webhooks are saved as plain text in the `Panel` folder, because the games and Discord need them that way. Anyone who can open that folder can read them.
- BGC does not touch your router. For friends to join from outside, you forward the game's ports yourself.

## What it connects to

| Address | Why | When |
| --- | --- | --- |
| Steam | Server downloads, build numbers, game pictures | Installs and update checks |
| api.steamcmd.net | Build numbers when SteamCMD gives none | Update checks |
| api.ipify.org | Your public address, for the invite you copy to friends | Every 30 minutes |
| raw.githubusercontent.com | The newest BGC version number | Once a day |
| discord.com | Alerts, if you add a webhook | When something happens |
| Tailscale | The phone page from anywhere, if you turn it on | While it is on |

There are no analytics, and nothing is sent to me.

## Files it keeps

All of these stay in `Panel` on your PC, and `.gitignore` keeps them out of Git.

| File | Holds |
| --- | --- |
| `servers.json` | Your servers and settings. `servers.json.bak` is the last good copy. |
| `discord.json`, `phones.json` | Webhooks and paired phones |
| `actions.log`, `panel-errors.log` | What BGC did, and anything that went wrong |
| `history.csv`, `sizes.csv`, `capacity.json` | The numbers behind the charts |
| `move-state.json` | How the last move went |
| `config-backups` | A copy of each game settings file from before you changed it |

## How it is tested

Every push builds the installer on a Windows machine at GitHub. `test/Test-Install.ps1` installs it, updates it and uninstalls it. `test/Test-BGC.ps1` uses a stand-in game server to check starting, clean stops, backups, traffic, schedules, moving between drives, a move that fails halfway, phone pairing and recovery from a damaged settings file. Then `test/Test-RealGame.ps1` installs a real Valheim server, runs it, stops it and checks that the world was saved.

The other games use the same steps, but only Valheim is installed from scratch by that test.
