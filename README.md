# anno1404-linux

One-shot installer that gets **ANNO 1404 Königsedition** (German Gold Edition DVD:
base game + Venice add-on) running on Ubuntu/Debian Linux via Wine.

Everything needed lives in this repo - including the official Ubisoft patch
installer (vendored in `patches/`), which removes the Tages copy protection.

## What you need

- The **ANNO 1404 Königsedition DVD** in the drive (mounted under `/media/...`)
- Ubuntu/Debian with apt (tested target: TUXEDO OS 24.04 / Ubuntu noble)
- Internet access for apt (the installer adds the official WineHQ repository)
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
again; finished steps are skipped. If the patch wizard fails, the run reports
that Tages is still active and patching is retried on the next run
(`--force-patches` re-runs it even after success).

### What happens

1. Installs a **current Wine from the official WineHQ repository**
   (`winehq-stable`; the stock Ubuntu Wine 9.0 has a bug that crashes
   this game - see "Why WineHQ wine" below), plus `winetricks`,
   `cabextract` and `icoutils`, and enables i386 multiarch (needs sudo)
2. Creates a dedicated Wine prefix at `~/Games/Anno1404/prefix`
   (Windows 7 profile) and maps the DVD as drive `D:`
3. Installs the DirectX and Visual C++ runtimes **from the DVD** (offline)
4. Runs the German InstallShield wizard - **you click through it once**
   (defaults are fine). The wizard opens in its own window and detaches from
   the terminal; the script notices and waits for you to finish it
5. Applies the vendored official patch - one short wizard:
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
repository is only needed to (re-)install, patch or update. (Older
versions of this repo put the launchers into the repository directory;
the next `./install.sh` run moves them to the game folder and removes
the old copies.)

The launchers do **not** modify the game's `Engine.ini` - the game runs
in the engine's auto-detect mode, which picks DX10 on the tested Intel
Arc iGPU and ran stably there. Do not hand-edit `DirectXVersion` in
`Engine.ini` (see Troubleshooting for what happened with forced DX9).
Note: the engine probes DX10 at startup, so do NOT disable Wine's
`d3d10*`/`d3d11` DLLs for this game (`WINEDLLOVERRIDES` with `=d`) -
the probe hard-crashes and the crash reporter floods the terminal with
"Excluding module" lines.

## Why WineHQ wine (not the distribution's Wine 9.0)

Ubuntu 24.04 ships Wine 9.0, whose memory manager (the "heap" inside
Wine's `ntdll`) has a bug that reliably kills Anno 1404 under load:
when the game allocates heavily (high graphics details, the map intro
cinematic, zooming into a big city), a thread dies with an access
violation *inside Wine's own code* while holding the process's main
heap lock. Every other thread then waits forever on that lock - the
game goes down without any warning, sometimes as a hard freeze,
sometimes with the crash reporter flooding the terminal with
"Excluding module" lines. Lowering the graphics details only delays
it; the Large Address Aware flag does not help against this one (it
addresses a different, real engine limitation and is still applied).

Captured crash logs show the mechanism: an access violation at an
address inside Wine's `ntdll` (`code=c0000005 addr=0x7bd353aa`),
followed by `RtlpWaitForCriticalSection ... "main process heap
section" ... blocked by` for the remaining threads. Disabling
WineD3D's multithreaded command stream (`csmt=0`) changes nothing.

A current Wine from the official WineHQ repository runs the game
stable at maximum details through the exact scenario that kills 9.0.
`install.sh` therefore adds the WineHQ apt repository and installs
`winehq-stable` from the very beginning. If you maintain packages
yourself (`--skip-packages`), install a current Wine - running this
game on stock Wine 9.x is not supported.

Environment overrides honored by `install.sh` / `uninstall.sh`:

| Variable | Meaning |
|---|---|
| `ANNO1404_HOME` | Install root (same as `--home`) |
| `ANNO1404_PREFIX` | Wine prefix location (default `$ANNO1404_HOME/prefix`) |
| `ANNO1404_GAME_DIR` | Game directory if you installed to a non-default path |
| `ANNO1404_DVD` | DVD mount point (same as `--dvd`) |

## Where things live

| What | Where |
|---|---|
| Game | `~/Games/Anno1404/prefix/drive_c/Program Files (x86)/...` |
| Wine prefix | `~/Games/Anno1404/prefix` |
| Launchers | `~/Games/Anno1404/start-anno1404*.sh` (menu entries in `~/.local/share/applications/`) |
| Savegames | `~/Documents/Anno 1404/Savegames`, `~/Documents/Anno 1404 Venice/Savegames` |
| Game config | in-prefix `%APPDATA%/Ubisoft/Anno1404*` (Engine.ini) |
| Patches | `patches/` in this repo (SHA256-verified before use) |

## Uninstall

```bash
./uninstall.sh
```

Removes the menu entries and legacy launcher scripts in this
repository, and - with confirmation - the game directory (prefix, game
and the launcher scripts in it). Back up `~/Documents/Anno 1404*` first
if you want to keep saves. The WineHQ apt repository and its packages
are system-wide and stay; remove them with apt if you no longer need
them.

## Troubleshooting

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
  expected; the GE has its own patch line (3.1), which this repo ships. If
  patch 3.1 itself refuses, a base-game patch may have modified the install
  first - delete the game directory and the state file
  (`~/Games/Anno1404/install-state.env`), re-run `./install.sh` and apply
  only 3.1.
- **Game dies instantly and the terminal floods with "Excluding module"
  lines**: that's the engine's crash reporter walking loaded modules after a
  startup crash. In earlier versions of these launchers the cause was the
  `d3d10`/`d3d11` DLL disables (see the DirectX note above) - fixed. To see
  the real error, run the game once without the launchers (they silence
  Wine's debug output): `cd` into the game dir and
  `WINEPREFIX=~/Games/Anno1404/prefix wine Anno4.exe`.
- **Black screen for a few seconds on first launch**: shader compilation.
  Give it 10-30 seconds.
- **Game crashes or freezes without warning under load - during the map
  intro cinematic, when zooming into a big city, or generally at high
  graphics details; sometimes the terminal floods with "Excluding
  module" lines**: this is the stock Wine 9.0 heap bug (see "Why WineHQ
  wine" above). Fix: use a current Wine from WineHQ - re-running
  `./install.sh` sets that up automatically. After switching,
  `./install.sh` updates the prefix once (a bit of extra time during
  the install, savegames are not affected). Lowering the graphics
  details only delays the crash, and the LAA flag does not help.
- **Wine shows a one-time "Wine Mono is not installed" GUI dialog**
  (typically after a Wine upgrade): Wine Mono is Wine's replacement
  for Microsoft's .NET Framework. A Wine upgrade updates the prefix
  on first use, and if that happens in a process without the
  installer's DLL overrides, Wine asks whether to download Wine Mono.
  ANNO 1404 does not use .NET: click No / cancel - the dialog is
  harmless and one-time. The installer and the launchers disable the
  `mscoree`/`mshtml` DLLs (`WINEDLLOVERRIDES`), and `./install.sh`
  updates the prefix itself, so in normal use (installer and
  launcher) the dialog never appears.
- **Freeze at "Segel setzen" with `DirectXVersion=9` in Engine.ini**:
  older versions of these launchers forced DirectX 9 via `Engine.ini`,
  and the game then froze at "Segel setzen" on stock Wine 9.0 -
  plausibly the same heap bug described above, though that was never
  re-verified. The launchers no longer touch `Engine.ini`. If your
  config still contains `DirectXVersion=9` (hand-edited, or leftover
  from an older launcher), delete the in-prefix `Ubisoft/Anno1404*`
  directories to reset it; the shader cache rebuilds on the next launch
  and savegames are not affected.
- **Bad performance, or rendering glitches such as invisible water (a
  DX10-mode issue reported by others)**: try DXVK, which routes
  Direct3D through Vulkan. It needs the 32-bit Vulkan userspace first
  (`sudo apt install libvulkan1:i386 mesa-vulkan-drivers:i386`), then
  drop DXVK's 32-bit DLLs (at least `d3d9.dll`; the tarball also ships
  DX10/11 components) into the game directory - not `syswow64` - and
  remove the files to revert. Untested in this repo's setup: one
  attempt without the i386 packages black-screened (audio, no picture).
  Default here is WineD3D auto-detect, which worked out of the box.
- **Crash at startup referencing d3dx9_*.dll**: run
  `WINEPREFIX=~/Games/Anno1404/prefix winetricks d3dx9` (needs network).
- **Multiplayer**: Ubisoft's online service is dead (shut down 2021). LAN and
  Direct-IP still work with Venice on patched installations.

## Patch provenance

The patch installer in `patches/` is the official Ubisoft/Related Designs
release *Patch 3.1 der Königsedition* (25.11.2010; equivalent of base game
1.3 + Venice 2.1 for the Gold Edition, identical changelog), mirrored by
patches-scrolls.com (downloaded and unpacked from their zip; see
`scripts/vendor-patches.sh` for the exact procedure). SHA256 checksum is in
`patches/SHA256SUMS` and verified by `install.sh` before use. The patch is a
copyrighted Ubisoft binary - keep this repo for personal use.

## Credits / references

- PCGamingWiki "Anno 1404" (retail Tages DRM removed by the official patch
  wave, LAA note, config paths)
- WineHQ (current wine builds - required over the distro's Wine 9.0,
  see "Why WineHQ wine")
- patches-scrolls.com (official patch mirror, Gold Edition section)
- annoinfo.de (patch notes for 3.1 / base 1.3 / Venice 2.1)
- ProtonDB (compatibility reports: Gold / trending Platinum)
