# anno1404-linux

One-shot installer that gets **ANNO 1404 Königsedition** (German Gold Edition DVD:
base game + Venice add-on) running on Ubuntu/Debian Linux via Wine.

Everything needed lives in this repo - including the official Ubisoft patch
installer (vendored in `patches/`), which removes the Tages copy protection.

## What you need

- The **ANNO 1404 Königsedition DVD** in the drive (mounted under `/media/...`)
- Ubuntu/Debian with apt (tested target: TUXEDO OS 24.04 / Ubuntu noble)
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

1. Installs `wine` (Ubuntu 24.04 ships Wine 9), `winetricks`, `cabextract`,
   `icoutils` and enables i386 multiarch (needs sudo)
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
7. Generates launchers:
   - `./start-anno1404.sh` - base game
   - `./start-anno1404-venice.sh` - Venice add-on (`Anno4.exe -addon`)
   - KDE/GNOME menu entries (icons extracted from the game exe)

The launchers do **not** modify the game's `Engine.ini` - the game runs
in the engine's auto-detect mode, which picks DX10 on the tested Intel
Arc iGPU (TUXEDO OS 24.04, Wine 9) and ran stably there. Do NOT force
DirectX 9 there by hand: DX9 via WineD3D stalls the renderer at the
start of a game (see Troubleshooting). Note: the engine probes DX10 at
startup, so do NOT disable Wine's `d3d10*`/`d3d11` DLLs for this game
(`WINEDLLOVERRIDES` with `=d`) - the probe hard-crashes and the crash
reporter floods the terminal with "Excluding module" lines.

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
| Savegames | `~/Documents/Anno 1404/Savegames`, `~/Documents/Anno 1404 Venice/Savegames` |
| Game config | in-prefix `%APPDATA%/Ubisoft/Anno1404*` (Engine.ini) |
| Patches | `patches/` in this repo (SHA256-verified before use) |

## Uninstall

```bash
./uninstall.sh
```

Removes the menu entries, launchers, prefix and game directory (with
confirmation; pass `--home PATH` if you installed elsewhere). Back up
`~/Documents/Anno 1404*` first if you want to keep saves.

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
- **Game freezes at the end of the loading screen or when clicking
  "Segel setzen", while the soundtrack keeps playing**: the renderer
  stalled - on Intel Arc iGPUs this is forced DirectX 9 via WineD3D
  (engine and audio keep running, graphics do not). The launchers leave
  `DirectXVersion` alone for exactly this reason. If your `Engine.ini`
  (in-prefix `%APPDATA%/Ubisoft/Anno1404*/Config/`) contains
  `DirectXVersion=9` - hand-edited, or leftover from an older version of
  these launchers - delete the in-prefix `Ubisoft/Anno1404*` directories
  to reset the config; the shader cache rebuilds on the next launch and
  savegames are not affected.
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
- patches-scrolls.com (official patch mirror, Gold Edition section)
- annoinfo.de (patch notes for 3.1 / base 1.3 / Venice 2.1)
- ProtonDB (compatibility reports: Gold / trending Platinum)
