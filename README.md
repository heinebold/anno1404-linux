# anno1404-linux

One-shot installer that gets **ANNO 1404 Königsedition** (German Gold Edition DVD:
base game + Venice add-on) running on Ubuntu/Debian Linux via Wine.

Everything needed lives in this repo except the ~230 MB official patch installer:
it is downloaded once at install time (from the public patch mirror,
checksum-verified) and cached in `patches/`. The patch removes the Tages
copy protection.

## What you need

- The **ANNO 1404 Königsedition DVD** in the drive (mounted under `/media/...`)
- Ubuntu/Debian with apt (tested target: TUXEDO OS 24.04 / Ubuntu noble)
- Internet access for apt (the installer adds the official WineHQ repository)
  and for the one-time patch download (~230 MB)
- ~12 GB free space in `$HOME`, sudo rights, a desktop session

## Usage

```bash
./install.sh
```

That's it. Optional flags:

| Flag | Meaning |
|---|---|
| `--dvd PATH` | DVD mount point if auto-detection fails |
| `--home PATH` | Install root (default `~/Games/Anno1404`) |
| `--skip-packages` | Don't apt-install wine & friends (use if you maintain packages yourself) |
| `--force-patches` | Re-run the patch wizard even if the patch was already applied |

The script is **idempotent** - if it aborts halfway (or you abort), just run it
again; finished steps are skipped. If the patch download or wizard fails,
the run reports that Tages is still active and it is retried on the next
run (`--force-patches` re-runs it even after success).

### Environment overrides

| Variable | Meaning |
|---|---|
| `ANNO1404_HOME` | Install root (same as `--home`) |
| `ANNO1404_PREFIX` | Wine prefix location (default `$ANNO1404_HOME/prefix`) |
| `ANNO1404_GAME_DIR` | Game directory if you installed to a non-default path |
| `ANNO1404_DVD` | DVD mount point (same as `--dvd`) |

### What happens

1. Installs a **current Wine from the official WineHQ repository**
   (`winehq-stable`; the stock Ubuntu Wine 9.0 has a bug that crashes
   this game - see "Why WineHQ wine" below), plus `winetricks`,
   `cabextract`, `icoutils`, `unzip` and `libnotify-bin` (desktop
   notification when a launcher falls back; and `gamescope` where the
   distribution ships it - Wayland display workaround), and enables
   i386 multiarch
   (needs sudo)
2. Creates a dedicated Wine prefix at `~/Games/Anno1404/prefix`
   (Windows 7 profile) and maps the DVD as drive `D:`
3. Installs the DirectX and Visual C++ runtimes **from the DVD** (offline)
4. Runs the German InstallShield wizard - **you click through it once**
   (defaults are fine). The wizard opens in its own window and detaches from
   the terminal; the script notices and waits for you to finish it
5. Applies the official patch - downloaded once from patches-scrolls.com,
   checksum-verified, cached in `patches/` (copying another machine's cached
   exe there skips the download) - one short wizard:
    - `anno1404_goldedition_3.1.exe` - **Patch 3.1 der Königsedition**, the
      only official patch for the Gold Edition (the regular base-game patches
      1.2/1.3 and Venice 2.1 *refuse* GE installs with "Dieser Patch ist nicht
      mit der Königsedition kompatibel"). It updates base game and Venice in
      one go and **removes the Tages DRM**: after this, no DVD in the drive
      and no activation is needed, ever. Afterwards the script asks you to
      confirm the wizard completed - InstallShield wizards can exit "OK"
      even when they refused, so the script does not trust the exit code
6. Sets the Large Address Aware flag on `Anno4.exe` (4 GB RAM instead of 2 GB,
   same stability fix GOG applied to their release in 2024)
7. Generates launchers in the game folder (`~/Games/Anno1404/`):
    - `start-anno1404.sh` - base game
    - `start-anno1404-venice.sh` - Venice add-on (`Anno4.exe -addon`)
    - KDE/GNOME menu entries (icons extracted from the game exe)

The game install is self-contained afterwards - the launchers live
next to the Wine prefix and reference only absolute paths, so this
repository is only needed to (re-)install, patch or update.

The launchers do **not** modify the game's `Engine.ini` - the game runs
in the engine's auto-detect mode, which picks DX10 on the tested Intel
Arc iGPU and ran stably there. Do not hand-edit `DirectXVersion` in
`Engine.ini` (a forced DX9 froze the game - see Troubleshooting), and
do not disable Wine's `d3d10*`/`d3d11` DLLs via `WINEDLLOVERRIDES`:
the engine probes DX10 at startup and hard-crashes.

## Why WineHQ wine (not the distribution's Wine 9.0)

Ubuntu 24.04 ships Wine 9.0, whose memory manager has a bug that
reliably crashes this game under load (map intro, big cities, high
details). `install.sh` therefore sets up the current `winehq-stable`
from the official WineHQ repository from the very beginning. If you
maintain the packages yourself (`--skip-packages`), provide a current
Wine - running this game on stock Wine 9.x is not supported. Crash
analysis and signatures: [TROUBLESHOOTING.md](TROUBLESHOOTING.md).

Note: the WineHQ packages take over the standard `wine` command -
`/usr/bin/wine` symlinks to `/opt/wine-stable/bin/wine` - so an
obsolete distribution Wine can simply be removed afterwards, by exact
package names: `sudo apt remove wine wine64 wine32:i386 libwine
fonts-wine`. Never use `apt remove 'wine*'`: that glob also matches
`winehq-stable` / `wine-stable*` and would remove the new Wine.

## Where things live

| What | Where |
|---|---|
| Game | `~/Games/Anno1404/prefix/drive_c/Program Files (x86)/...` |
| Wine prefix | `~/Games/Anno1404/prefix` |
| Launchers | `~/Games/Anno1404/start-anno1404*.sh` (menu entries in `~/.local/share/applications/`) |
| Savegames | `~/Documents/Anno 1404/Savegames`, `~/Documents/Anno 1404 Venice/Savegames` |
| Game config | in-prefix `%APPDATA%/Ubisoft/Anno1404*` (Engine.ini) |
| Patch cache | `patches/` in this repo (downloaded once, gitignored; SHA256-verified before use) |

## Uninstall

```bash
./uninstall.sh
```

Removes the menu entries (including any KDE "shadow" copies - see
Troubleshooting) and legacy launcher scripts in this repository, and -
with confirmation - the game directory (prefix, game
and the launcher scripts in it). Back up `~/Documents/Anno 1404*` first
if you want to keep saves. The WineHQ apt repository and its packages
are system-wide and stay; remove them with apt if you no longer need
them.

## Troubleshooting

Basics for install and launch. Deeper dives - the Wine 9.0 heap-bug
crash analysis, "Excluding module" diagnostics, crash-evidence
capture, DXVK - live in [TROUBLESHOOTING.md](TROUBLESHOOTING.md).

- **"Anno4.exe not found" right after the installer started**: normal
  race - the DVD's `setup.exe` only bootstraps the real InstallShield
  wizard, which runs in its own window. Finish the wizard, press Enter in
  the terminal when asked. If the script already died: just re-run
  `./install.sh` - it detects the completed install and resumes at the
  patch step.
- **Installer fails / hangs under Wine**: kill it, delete
  `~/Games/Anno1404/prefix`, retry. If InstallShield keeps failing, set the
  prefix to 32-bit before creating it: `WINEARCH=win32` in the environment
  (delete the prefix dir first).
- **Patch wizard says version doesn't match**: the base-game patches
  (1.2 / 1.3 / Venice 2.1) refuse to install on the Königsedition - that's
  expected; the GE has its own patch line (3.1), which this repo
  downloads and caches for you. If
  patch 3.1 itself refuses, a base-game patch may have modified the install
  first - delete the game directory and the state file
  (`~/Games/Anno1404/install-state.env`), re-run `./install.sh` and apply
  only 3.1.
- **Patch download failed or checksum mismatch**: the public mirror may
  be down or changed. Get `anno1404_goldedition_3.1.exe` from any source
  (another machine's `patches/` dir, a backup), drop it into `patches/` in
  this repo and re-run `./install.sh` - the checksum in
  `patches/SHA256SUMS` is verified before use, so a good copy from
  anywhere works. Without the patch the game still installs, but Tages
  stays active (the DVD must stay in the drive).
- **Game dies instantly and the terminal floods with "Excluding
  module" lines**: a startup crash - the engine's crash reporter walking
  loaded modules. To see the real error, run the game once without the
  launchers (they silence Wine's debug output): `cd` into the game dir and
  `WINEPREFIX=~/Games/Anno1404/prefix wine Anno4.exe`. Known causes:
  [TROUBLESHOOTING.md](TROUBLESHOOTING.md).
- **Black screen for a few seconds on first launch**: shader
  compilation. Give it 10-30 seconds.
- **Game crashes or freezes under load** - during the map intro
  cinematic, when zooming into a big city, or generally at high
  graphics details: the Wine 9.0 heap bug. Fix: a current Wine from
  WineHQ - re-running `./install.sh` sets that up automatically
  (the prefix updates itself once during the install, savegames are
  not affected; analysis: [TROUBLESHOOTING.md](TROUBLESHOOTING.md)).
- **Freeze at "Segel setzen"**: a forced `DirectXVersion=9`
  (hand-edited `Engine.ini`) froze the game on stock Wine 9.0 - use
  the engine's auto-detect (the launchers' default). Recover by
  deleting the in-prefix `Ubisoft/Anno1404*` directories (savegames
  are not affected); the shader cache rebuilds on the next launch.
- **Fullscreen / display issues on multi-monitor Wayland sessions**:
  fullscreen works on current Wine (11.x). But when any screen is
  scaled above 100% (e.g. a laptop panel at 1.75), the game's
  resolution list shows the real modes multiplied by that factor
  (3440x1440 appears as 6020x2520) - and picking such a mode gives a
  tiny HUD, soft text and tripled fill rate. Fix: gamescope, or a
  temporary scale toggle with exact-state restore - both engage
  automatically at launch when needed (KDE/Wayland), see
  [TROUBLESHOOTING.md](TROUBLESHOOTING.md). X11 sessions
  are unaffected. If fullscreen still ignores mouse clicks (old
  Wine 9.0 setups): play windowed, or use a Wine virtual desktop.
- **Wine shows a one-time "Wine Mono is not installed" GUI dialog**
  (typically after a Wine upgrade): Wine Mono is Wine's replacement
  for Microsoft's .NET Framework. ANNO 1404 does not use .NET: click
  No / cancel - the dialog is harmless and one-time. The installer
  and the launchers disable the `mscoree`/`mshtml` DLLs
  (`WINEDLLOVERRIDES`) and `./install.sh` updates the prefix itself,
  so in normal use it never appears.
- **Menu entry says "Could not find the program ..." after an update**:
  desktop environments cache menu entries, and KDE's "Edit Application"
  dialog creates *shadow copies* in `~/.local/share/applications/`
  (e.g. `kde-*.desktop`) that override the installer's `.desktop` files -
  the menu then keeps launching a stale launcher path. `./install.sh`
  detects such entries and offers to delete them; `./uninstall.sh`
  removes them along with its own. Manually: keep only
  `anno1404.desktop` and `anno1404-venice.desktop` there - anything
  else referencing `start-anno1404` is a shadow. If right-click
  actions or their labels then still do not show: KDE's caching
  defeated even a logout on the tested machine - interact with the
  entry (that worked), see
  [TROUBLESHOOTING.md](TROUBLESHOOTING.md) ("KDE menu entries").
- **Crash at startup referencing d3dx9_*.dll**: run
  `WINEPREFIX=~/Games/Anno1404/prefix winetricks d3dx9` (needs network).
- **Multiplayer**: Ubisoft's online service is dead (shut down 2021). LAN and
  Direct-IP still work with Venice on patched installations.

## Patch provenance

The patch applied by `install.sh` is the official Ubisoft/Related Designs
release *Patch 3.1 der Königsedition* (25.11.2010; equivalent of base game
1.3 + Venice 2.1 for the Gold Edition, identical changelog). The repo
deliberately does **not** ship this ~230 MB copyrighted binary: it is
downloaded once at install time from patches-scrolls.com (the public patch
mirror, Gold Edition section; see `scripts/vendor-patches.sh` for the
exact procedure) and cached in `patches/`. Its SHA256 checksum is pinned
in `patches/SHA256SUMS` and verified before use, so a copy from any other
source (another machine's cache, a backup) works too - drop it into
`patches/` and re-run. Keep the binary for personal use only.

## Credits / references

- PCGamingWiki "Anno 1404" (retail Tages DRM removed by the official patch
  wave, LAA note, config paths)
- WineHQ (current wine builds - required over the distro's Wine 9.0,
  see "Why WineHQ wine")
- patches-scrolls.com (official patch mirror, Gold Edition section)
- annoinfo.de (patch notes for 3.1 / base 1.3 / Venice 2.1)
- ProtonDB (compatibility reports: Gold / trending Platinum)
