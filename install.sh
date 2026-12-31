#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GAME_HOME="${ANNO1404_HOME:-$HOME/Games/Anno1404}"
DVD="${ANNO1404_DVD:-}"
SKIP_PACKAGES=0
FORCE_PATCHES=0

die()  { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }
info() { printf '\n\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mWARN:\033[0m %s\n' "$*" >&2; }
pause_() { printf '%s' "$*"; read -r || true; }
confirm_() {
    local answer
    read -r -p "$1 [y/N] " answer
    [[ $answer == [yYjJ]* ]]
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --dvd) [[ $# -ge 2 ]] || die "--dvd requires a path"; DVD="$2"; shift 2 ;;
        --home) [[ $# -ge 2 ]] || die "--home requires a path"; GAME_HOME="$2"; shift 2 ;;
        --skip-packages) SKIP_PACKAGES=1; shift ;;
        --force-patches) FORCE_PATCHES=1; shift ;;
        *) die "unknown option: $1 (supported: --dvd PATH, --home PATH, --skip-packages, --force-patches)" ;;
    esac
done

PREFIX="${ANNO1404_PREFIX:-$GAME_HOME/prefix}"
STATE_FILE="$GAME_HOME/install-state.env"
GAME_DIR="${ANNO1404_GAME_DIR:-}"
export WINEPREFIX="$PREFIX"
export WINEDEBUG=-all
export WINEDLLOVERRIDES="mscoree,mshtml="

[[ $EUID -eq 0 ]] && die "do not run this script as root; only the apt commands use sudo"

preflight() {
    info "Preflight checks"

    if [[ -r /etc/os-release ]]; then
        . /etc/os-release
        case " ${ID_LIKE:-} ${ID:-} " in
            *" ubuntu "*|*" debian "*) : ;;
            *) warn "untested distribution '${PRETTY_NAME:-unknown}' (script targets Ubuntu/Debian apt)" ;;
        esac
    fi

    if [[ -z ${DISPLAY:-} && -z ${WAYLAND_DISPLAY:-} ]]; then
        die "no display server found (DISPLAY/WAYLAND_DISPLAY unset); the InstallShield wizard and Wine need a graphical session"
    fi

    command -v sudo >/dev/null 2>&1 || die "sudo not found; needed to install packages"

    local avail_kb df_target
    df_target="$GAME_HOME"
    while [[ ! -d "$df_target" && "$df_target" != "/" ]]; do
        df_target="$(dirname "$df_target")"
    done
    avail_kb=$(df -Pk "$df_target" | awk 'NR==2 {print $4}')
    if (( avail_kb < 12 * 1024 * 1024 )); then
        die "less than 12 GB free near '$df_target' (game ~6 GB + Wine prefix + patch working data)"
    fi
    printf '  Free space near %s: %s GB\n' "$df_target" "$(( avail_kb / 1024 / 1024 ))"
}

WINEHQ_BIN="/opt/wine-stable/bin/wine"

ensure_wine() {
    if [[ -x $WINEHQ_BIN ]]; then
        printf '  WineHQ wine already installed: %s\n' "$("$WINEHQ_BIN" --version 2>/dev/null || echo 'unknown version')"
        return 0
    fi
    local suite codename
    . /etc/os-release 2>/dev/null || true
    case " ${ID_LIKE:-} ${ID:-} " in
        *" ubuntu "*) suite=ubuntu ;;
        *" debian "*) suite=debian ;;
        *) die "cannot determine an ubuntu/debian suite for the WineHQ repository; install winehq-stable manually per https://www.winehq.org and re-run" ;;
    esac
    codename="${VERSION_CODENAME:-}"
    [[ -n $codename ]] || die "could not determine the distribution codename; install winehq-stable manually per https://www.winehq.org and re-run"
    info "Installing a current Wine from the official WineHQ repository (stock Wine 9.0 crashes this game - see README)"
    sudo mkdir -pm755 /etc/apt/keyrings
    if command -v wget >/dev/null 2>&1; then
        sudo wget -q -O /etc/apt/keyrings/winehq-archive.key https://dl.winehq.org/wine-builds/winehq.key \
            || die "failed to download the WineHQ signing key (network needed)"
        sudo wget -q -NP /etc/apt/sources.list.d/ "https://dl.winehq.org/wine-builds/$suite/dists/$codename/winehq-$codename.sources" \
            || die "failed to add the WineHQ apt source for '$suite $codename' (is your release supported by winehq.org?)"
    else
        sudo curl -fsSL -o /etc/apt/keyrings/winehq-archive.key https://dl.winehq.org/wine-builds/winehq.key \
            || die "failed to download the WineHQ signing key (network needed)"
        sudo curl -fsSL -o "/etc/apt/sources.list.d/winehq-$codename.sources" "https://dl.winehq.org/wine-builds/$suite/dists/$codename/winehq-$codename.sources" \
            || die "failed to add the WineHQ apt source for '$suite $codename' (is your release supported by winehq.org?)"
    fi
    sudo apt-get update || die "apt update failed after adding the WineHQ repository"
    sudo apt-get install -y --install-recommends winehq-stable || die "winehq-stable installation failed"
    [[ -x $WINEHQ_BIN ]] || die "winehq-stable installed but $WINEHQ_BIN not found - unexpected, please report"
}

resolve_wine() {
    if [[ -x $WINEHQ_BIN ]]; then
        WINE_BIN="$WINEHQ_BIN"
    else
        WINE_BIN="$(command -v wine 2>/dev/null || true)"
        [[ -n $WINE_BIN ]] || die "wine is not available; install winehq-stable (recommended, see README) or drop --skip-packages"
    fi
    export WINE="$WINE_BIN"
    WINE_VERSION="$("$WINE_BIN" --version 2>/dev/null || echo 'unknown version')"
    case $WINE_VERSION in
        wine-9.*|wine-8.*|wine-7.*|wine-6.*)
            warn "Wine '$WINE_VERSION' is affected by a known heap bug that crashes Anno 1404 under high graphics load (see README: 'Why WineHQ wine')" ;;
    esac
    printf '  Using Wine: %s (%s)\n' "$WINE_VERSION" "$WINE_BIN"
}

ensure_packages() {
    info "Checking host packages (WineHQ wine, winetricks, cabextract, icoutils, unzip, libnotify-bin; gamescope optional)"
    if (( SKIP_PACKAGES )); then
        warn "skipping package installation (--skip-packages)"
    else
        local missing=()
        for cmd in winetricks cabextract unzip; do
            command -v "$cmd" >/dev/null 2>&1 || missing+=("$cmd")
        done
        command -v wrestool >/dev/null 2>&1 && command -v icotool >/dev/null 2>&1 || missing+=(icoutils)
        command -v notify-send >/dev/null 2>&1 || missing+=(libnotify-bin)
        command -v curl >/dev/null 2>&1 || command -v wget >/dev/null 2>&1 || missing+=(curl)
        if ! dpkg --print-foreign-architectures 2>/dev/null | grep -q '^i386$'; then
            sudo dpkg --add-architecture i386
            sudo apt-get update
        fi
        ensure_wine
        if (( ${#missing[@]} > 0 )); then
            sudo apt-get install -y "${missing[@]}" || die "failed to install: ${missing[*]}"
        else
            printf '  helper packages already installed\n'
        fi
        if command -v gamescope >/dev/null 2>&1; then
            printf '  gamescope already installed\n'
        elif sudo apt-get install -y gamescope; then
            printf '  gamescope installed (Wayland native-resolution workaround available)\n'
        else
            warn "gamescope is not available from your distribution's repositories - the Wayland native-resolution workaround stays inactive until you provide gamescope yourself (build recipe: TROUBLESHOOTING.md, 'Fix A'); the launchers fall back to plain Wine or the scale toggle"
        fi
    fi
    resolve_wine
}

is_installed() {
    [[ -n ${GAME_DIR:-} && -f "$GAME_DIR/Anno4.exe" ]]
}

load_state() {
    STATE_GAME_DIR=""
    PATCHED=0
    [[ -f $STATE_FILE ]] || return 0
    STATE_GAME_DIR="$(sed -n 's/^GAME_DIR=//p' "$STATE_FILE" | tail -n 1)"
    PATCHED="$(sed -n 's/^PATCHED=//p' "$STATE_FILE" | tail -n 1)"
    PATCHED="${PATCHED:-0}"
    if [[ -z ${GAME_DIR:-} ]]; then
        GAME_DIR="$STATE_GAME_DIR"
    fi
}

write_state() {
    mkdir -p "$GAME_HOME"
    printf 'GAME_DIR=%s\nPATCHED=%s\n' "$GAME_DIR" "${PATCHED:-0}" > "$STATE_FILE"
}

find_dvd() {
    if [[ -n $DVD ]]; then
        :
    else
        local candidates=() c
        shopt -s nullglob
        candidates=(
            "/media/$USER/"Anno*1404*
            /media/*/Anno*1404*
            "/run/media/$USER/"Anno*1404*
        )
        shopt -u nullglob
        for c in "${candidates[@]}"; do
            if [[ -f "$c/setup.exe" && -f "$c/data2.cab" ]]; then
                DVD="$c"
                break
            fi
        done
    fi
    [[ -n $DVD ]] || die "ANNO 1404 DVD not found; insert it and retry, or pass --dvd /path/to/disc"
    [[ -f "$DVD/setup.exe" && -f "$DVD/data2.cab" ]] || die "'$DVD' does not look like the ANNO 1404 Königsedition DVD (setup.exe/data2.cab missing)"
    printf '  DVD: %s\n' "$DVD"
}

init_prefix() {
    info "Preparing Wine prefix at $PREFIX (Windows 7 profile)"
    mkdir -p "$GAME_HOME"
    if [[ ! -d "$PREFIX" ]]; then
        "$WINE_BIN" wineboot -i
    fi
    if ! "$WINE_BIN" reg add 'HKLM\Software\Wine' /v Version /t REG_SZ /d win7 /f >/dev/null 2>&1; then
        warn "could not set Windows version via reg; continuing with prefix default"
    fi
    ln -sfn "$DVD" "$PREFIX/dosdevices/d::"
    printf '  DVD mapped as drive D: for the installer\n'
}

update_prefix() {
    if [[ -d "$PREFIX" ]]; then
        info "Updating Wine prefix for the current wine (if needed)"
        "$WINE_BIN" wineboot -u \
            || warn "wineboot -u failed; continuing (a prefix in use or a broken prefix may need manual attention)"
    fi
}

install_prereqs() {
    if [[ -f "$DVD/support/vcredist_x86.exe" ]]; then
        info "Installing Visual C++ runtime from the DVD"
        "$WINE_BIN" "$DVD/support/vcredist_x86.exe" /Q || warn "vcredist reported an error; continuing (usually harmless under Wine)"
    fi
    if [[ -f "$DVD/support/DirectX/DXSETUP.exe" ]]; then
        info "Installing DirectX runtime from the DVD"
        "$WINE_BIN" "$DVD/support/DirectX/DXSETUP.exe" /silent || warn "DXSETUP reported an error; checking whether d3dx9 landed anyway"
    fi
    if ! ls "$PREFIX/drive_c/windows/syswow64/"d3dx9_*.dll >/dev/null 2>&1 \
       && ! ls "$PREFIX/drive_c/windows/system32/"d3dx9_*.dll >/dev/null 2>&1; then
        warn "no d3dx9_*.dll found in the prefix; falling back to winetricks (needs network)"
        winetricks -q d3dx9 || warn "winetricks d3dx9 failed; the game may miss d3dx9 DLLs"
    else
        printf '  d3dx9 runtime present\n'
    fi
}

find_game_dir() {
    local exes=() found
    shopt -s nullglob
    exes=(
        "$PREFIX/drive_c/Program Files (x86)/Ubisoft/Related Designs/"*/Anno4.exe
        "$PREFIX/drive_c/Program Files/Ubisoft/Related Designs/"*/Anno4.exe
        "$PREFIX/drive_c/Program Files (x86)/"*/Related\ Designs/*/Anno4.exe
    )
    shopt -u nullglob
    if (( ${#exes[@]} > 1 )); then
        mapfile -t exes < <(printf '%s\n' "${exes[@]}" | sort -u)
    fi
    if (( ${#exes[@]} == 0 )); then
        found="$(find "$PREFIX/drive_c" -maxdepth 7 -type f -name Anno4.exe 2>/dev/null | head -n 1)"
        [[ -n $found ]] && exes+=("$found")
    fi
    (( ${#exes[@]} == 0 )) && return 1
    GAME_DIR="$(dirname "${exes[0]}")"
    if (( ${#exes[@]} > 1 )); then
        warn "multiple Anno4.exe found; using '$GAME_DIR'"
    fi
    return 0
}

run_installer() {
    info "Launching the ANNO 1404 Königsedition installer (German InstallShield wizard)"
    pause_ "A setup wizard will open in its own window (the setup.exe bootstrapper may return immediately - that is normal). Install with the defaults (or your preferred path on drive C:). Press Enter to start... "
    if ! ( cd "$DVD" && "$WINE_BIN" setup.exe ); then
        warn "setup.exe exited non-zero; checking whether the game actually installed"
    fi

    if ! find_game_dir; then
        info "The InstallShield wizard is still running in its own window (setup.exe only bootstraps it)"
        pause_ "Complete the wizard all the way to its final page, then press Enter here to continue... "
        if ! find_game_dir; then
            die "Anno4.exe not found in the prefix. If you installed to a non-default location, re-run with ANNO1404_GAME_DIR=/path/to/game"
        fi
    fi
    [[ -f "$GAME_DIR/Anno4.exe" ]] || die "Anno4.exe not found at '$GAME_DIR'"
    PATCHED=0
    write_state
    printf '  Game installed in: %s\n' "$GAME_DIR"
}

ensure_game() {
    if is_installed; then
        [[ $STATE_GAME_DIR == "$GAME_DIR" ]] || PATCHED=0
        write_state
        info "Existing installation detected at '$GAME_DIR' - skipping DVD and installer steps"
        return
    fi
    GAME_DIR="${ANNO1404_GAME_DIR:-}"
    if [[ -n $GAME_DIR ]]; then
        if [[ -f "$GAME_DIR/Anno4.exe" ]]; then
            [[ $STATE_GAME_DIR == "$GAME_DIR" ]] || PATCHED=0
            write_state
            info "Using game directory from ANNO1404_GAME_DIR: '$GAME_DIR'"
            return
        fi
        die "ANNO1404_GAME_DIR='$GAME_DIR' does not contain Anno4.exe"
    fi
    if [[ -d $PREFIX ]] && find_game_dir; then
        [[ $STATE_GAME_DIR == "$GAME_DIR" ]] || PATCHED=0
        write_state
        info "Found a completed install from a previous run at '$GAME_DIR' - skipping the installer"
        return
    fi
    find_dvd
    init_prefix
    install_prereqs
    run_installer
}

apply_patches() {
    if [[ ${PATCHED:-0} == 1 && $FORCE_PATCHES -eq 0 ]]; then
        info "Patches already applied - skipping (use --force-patches to redo)"
        return
    fi
    local patch_exe="$REPO_DIR/patches/anno1404_goldedition_3.1.exe"
    if [[ ! -f "$patch_exe" ]]; then
        info "Patch not cached - downloading it once (~230 MB from patches-scrolls.com)"
        if ! bash "$REPO_DIR/scripts/vendor-patches.sh"; then
            warn "patch download failed"
            warn "continuing WITHOUT the patch: Tages DRM stays active (the DVD must stay in the drive)"
            warn "get 'anno1404_goldedition_3.1.exe' from any source (another machine's patches/ dir, a backup), drop it into '$REPO_DIR/patches/', then re-run ./install.sh"
            PATCHED=0
            write_state
            return
        fi
    fi
    info "Verifying patch checksum"
    if ! ( cd "$REPO_DIR/patches" && sha256sum -c SHA256SUMS ); then
        warn "patch checksum mismatch - delete '$patch_exe' and re-run to re-download, or place a good copy there manually"
        warn "continuing WITHOUT the patch: Tages DRM stays active (the DVD must stay in the drive)"
        PATCHED=0
        write_state
        return
    fi

    info "Applying the official patch (opens a short wizard; just click through)"
    pause_ "Patch 3.1 (Koenigsedition) - the only official patch for the Gold Edition; it updates the base game AND Venice and removes the Tages copy protection. Press Enter to start... "
    local wizard_exit=0
    ( cd "$REPO_DIR/patches" && "$WINE_BIN" ./anno1404_goldedition_3.1.exe ) || wizard_exit=1
    pause_ "If the patch wizard window is still open, let it finish and close, then press Enter... "
    if [[ $wizard_exit -ne 0 ]]; then
        warn "the patch wizard exited with an error - Tages is still active. Re-run ./install.sh to retry."
        PATCHED=0
        write_state
        return
    fi
    if ! confirm_ "Did the patch wizard complete successfully (an 'already installed' notice also counts)?"; then
        warn "patch 3.1 not confirmed - Tages may still be active. Re-run ./install.sh to retry."
        PATCHED=0
        write_state
        return
    fi

    PATCHED=1
    write_state
    printf '  After this patch no DVD and no activation is needed to play.\n'
}

apply_laa() {
    info "Setting Large Address Aware flag on Anno4.exe (4 GB RAM stability fix)"
    if python3 "$REPO_DIR/scripts/laa-patch.py" "$GAME_DIR/Anno4.exe"; then
        LAA_OK=1
    else
        warn "LAA patch failed; the game still runs, just with a 2 GB memory ceiling"
    fi
}

venice_args() {
    local found=0 lnk
    shopt -s nullglob nocaseglob
    for lnk in "$PREFIX/drive_c/users/"*"/Start Menu/Programs/"*.lnk "$PREFIX/drive_c/users/"*"/Start Menu/Programs/"*/*.lnk; do
        if { strings "$lnk" 2>/dev/null; strings -el "$lnk" 2>/dev/null; } | grep -qi 'addon'; then
            found=1
            break
        fi
    done
    shopt -u nullglob nocaseglob
    if (( ! found )); then
        warn "could not confirm the Venice launch parameter from Start Menu shortcuts; using '-addon'"
    fi
    printf '%s' "-addon"
}

extract_icon() {
    local icon_dir="$GAME_HOME/icons" png
    mkdir -p "$icon_dir"
    wrestool -x -t14 -o "$icon_dir" "$GAME_DIR/Anno4.exe" 2>/dev/null || return 1
    icotool -x -o "$icon_dir" "$icon_dir"/*.ico 2>/dev/null || true
    png="$(find "$icon_dir" -name '*.png' -printf '%s %p\n' 2>/dev/null | sort -rn | head -n 1 | cut -d' ' -f2-)"
    [[ -n $png ]] || return 1
    printf '%s' "$png"
}

gen_launcher() {
    local file="$1" args="$2"
    cat > "$file" <<EOF
#!/usr/bin/env bash
set -euo pipefail
PREFIX="$PREFIX"
GAME_DIR="$GAME_DIR"
GAME_HOME="$GAME_HOME"
ARGS="$args"
export WINEPREFIX="\$PREFIX" WINEDEBUG=-all
export WINEDLLOVERRIDES="mscoree,mshtml=d"
WINE_BIN="/opt/wine-stable/bin/wine"
[[ -x "\$WINE_BIN" ]] || WINE_BIN="\$(command -v wine)"
cd "\$GAME_DIR"

warn() {
    printf 'ANNO 1404 launcher: %s\n' "\$*" >&2
    if [[ -n \${GAME_HOME:-} ]]; then
        printf '%s %s\n' "\$(date '+%F %T')" "\$*" >> "\$GAME_HOME/.display-state-restore.log" 2>/dev/null || true
    fi
    if [[ ! -t 2 ]] && command -v notify-send >/dev/null 2>&1; then
        notify-send -a "ANNO 1404" "ANNO 1404 launcher" "\$*" || true
    elif [[ ! -t 2 ]] && command -v kdialog >/dev/null 2>&1; then
        kdialog --title "ANNO 1404 launcher" --passivepopup "\$*" 5 || true
    fi
}
run_plain() { exec "\$WINE_BIN" Anno4.exe \$ARGS; }

MODE=auto
SCREEN=""
while (( \$# > 0 )); do
    case "\$1" in
        --gamescope) MODE=gamescope ;;
        --toggle) MODE=toggle ;;
        --screen)
            if [[ \$# -ge 2 && \$2 != --* ]]; then
                SCREEN="\$2"; shift
            else
                warn "'--screen' needs a display name as its value (names from 'kscreen-doctor -o'); ignoring it"
            fi ;;
        *) warn "unknown option '\$1' (supported: --gamescope, --toggle, --screen NAME); ignoring it" ;;
    esac
    shift
done

if [[ -z \${WAYLAND_DISPLAY:-} ]]; then
    [[ "\$MODE" == auto ]] || warn "X11 session: no Wayland scaling here, display workarounds are not needed"
    run_plain
fi

BACKUP_FILE="\$GAME_HOME/.display-state-backup"

Q_NAMES=() Q_SCALES=() Q_POSES=() Q_GEOMS=()
refresh_state() {
    Q_NAMES=() Q_SCALES=() Q_POSES=() Q_GEOMS=()
    local n s p g
    while IFS=\$'\\t' read -r n s p g; do
        [[ -n \$n ]] || continue
        Q_NAMES+=("\$n") Q_SCALES+=("\$s") Q_POSES+=("\$p") Q_GEOMS+=("\$g")
    done <<< "\$(timeout 10 kscreen-doctor -o 2>/dev/null | python3 -c '
import sys, re
ansi = re.compile(r"\\x1b\\[[0-9;]*m")
out = []
name = None
scale = None
px = None
py = None
lw = None
def emit():
    if name and scale is not None and px is not None:
        out.append("\\t".join([name, scale, px + "," + py, lw or "0x0"]))
for line in sys.stdin:
    t = ansi.sub("", line).strip()
    m = re.search(r"Output: [0-9]+ (\\S+)", t)
    if m:
        emit()
        name = m.group(1)
        scale = None
        px = None
        py = None
        lw = None
    m = re.search(r"Scale: ([0-9.]+)", t)
    if m:
        scale = m.group(1)
    m = re.search(r"Geometry: (-?[0-9]+),(-?[0-9]+)(?: ([0-9]+x[0-9]+))?", t)
    if m:
        px = m.group(1)
        py = m.group(2)
        lw = m.group(3)
emit()
print("\\n".join(out))
' || true)"
    return 0
}

check_scale() { # check_scale <name> <scale>; 0 = matches or output absent
    local n="\$1" s="\$2" i
    for i in "\${!Q_NAMES[@]}"; do
        if [[ \${Q_NAMES[\$i]} == "\$n" ]]; then
            [[ \${Q_SCALES[\$i]} == "\$s" ]] && return 0
            return 1
        fi
    done
    return 0
}

check_pos() { # check_pos <name> <x,y>; 0 = matches or output absent
    local n="\$1" p="\$2" i
    for i in "\${!Q_NAMES[@]}"; do
        if [[ \${Q_NAMES[\$i]} == "\$n" ]]; then
            [[ \${Q_POSES[\$i]} == "\$p" ]] && return 0
            return 1
        fi
    done
    return 0
}

state_of() { # state_of <name> -> human-readable current scale and position
    local n="\$1" i
    for i in "\${!Q_NAMES[@]}"; do
        if [[ \${Q_NAMES[\$i]} == "\$n" ]]; then
            printf 'scale %s at %s' "\${Q_SCALES[\$i]}" "\${Q_POSES[\$i]}"
            return 0
        fi
    done
    printf 'not connected'
}

seen_output() { # seen_output <name>; 0 = the output is listed in the last query
    local n="\$1" i
    for i in "\${!Q_NAMES[@]}"; do
        [[ \${Q_NAMES[\$i]} == "\$n" ]] && return 0
    done
    return 1
}
any_overlap() { # any_overlap; 0 = two outputs in the current state overlap
    local i j
    for i in "\${!Q_NAMES[@]}"; do
        for j in "\${!Q_NAMES[@]}"; do
            (( j > i )) || continue
            if (( \${Q_POSES[i]%%,*} < \${Q_POSES[j]%%,*} + \${Q_GEOMS[j]%%x*} \\
                  && \${Q_POSES[j]%%,*} < \${Q_POSES[i]%%,*} + \${Q_GEOMS[i]%%x*} \\
                  && \${Q_POSES[i]#*,} < \${Q_POSES[j]#*,} + \${Q_GEOMS[j]#*x} \\
                  && \${Q_POSES[j]#*,} < \${Q_POSES[i]#*,} + \${Q_GEOMS[i]#*x} )); then
                return 0
            fi
        done
    done
    return 1
}

refresh_checked() { # refresh_checked [quiet] - refresh_state; 1 if it comes back empty
    local quiet="\${1:-}"
    refresh_state
    if (( \${#Q_NAMES[@]} == 0 )) && command -v kscreen-doctor >/dev/null 2>&1; then
        sleep 1
        refresh_state
        if (( \${#Q_NAMES[@]} == 0 )); then
            [[ "\$quiet" == "quiet" ]] || warn "could not re-read the display state (kscreen-doctor failed); changes were applied but not verified"
            return 1
        fi
    fi
    return 0
}

spawn_watcher() { # detached guard: re-assert the restored layout for a while
    command -v kscreen-doctor >/dev/null 2>&1 || return 0
    local vals
    vals="\$(cat "\$BACKUP_FILE" 2>/dev/null)" || return 0
    [[ -n \$vals ]] || return 0
    (
        WLOG="\$GAME_HOME/.display-state-watch.log"
        fixes=0 poll=0 fixed=0
        maxpoll=\${ANNO_WATCH_N:-30}
        while :; do
            (( poll >= maxpoll )) && exit 0
            poll=\$(( poll + 1 ))
            sleep \${ANNO_WATCH_SLEEP:-0.5} || exit 0
            refresh_state || exit 0
            (( \${#Q_NAMES[@]} > 0 )) || continue
            fixed=0
            while read -r n s p; do
                [[ -n \$n ]] || continue
                for qi in "\${!Q_NAMES[@]}"; do
                    [[ \${Q_NAMES[qi]} == "\$n" ]] || continue
                    if [[ \${Q_SCALES[qi]} != "\$s" ]]; then
                        printf '%s scale of %s is %s, wanted %s - re-applying\n' "\$(date +%H:%M:%S)" "\$n" "\${Q_SCALES[qi]}" "\$s" >>"\$WLOG"
                        kscreen-doctor "output.\$n.scale.\$s" >/dev/null 2>&1 || true
                        fixed=1
                    fi
                    if [[ -n \$p && \${Q_POSES[qi]} != "\$p" ]]; then
                        printf '%s position of %s is %s, wanted %s - re-applying\n' "\$(date +%H:%M:%S)" "\$n" "\${Q_POSES[qi]}" "\$p" >>"\$WLOG"
                        kscreen-doctor "output.\$n.position.\$p" >/dev/null 2>&1 || true
                        fixed=1
                    fi
                    break
                done
            done <<< "\$vals"
            if (( fixed )); then
                fixes=\$(( fixes + 1 ))
                if (( fixes >= 3 )); then
                    printf '%s gave up re-applying the saved display state after 3 correction rounds\n' "\$(date +%H:%M:%S)" >>"\$WLOG"
                    exit 0
                fi
            fi
        done
    ) >/dev/null 2>&1 &
    disown 2>/dev/null || true
    return 0
}

replay_backup() { # replay_backup [nowatch] - heal the layout back to the baseline
    local watch=1
    [[ "\${1:-}" == "nowatch" ]] && watch=0
    [[ -f \$BACKUP_FILE ]] || return 0
    local n s p bad=0 retry=0 finalbad=0 qok=1 gone=""
    refresh_checked || qok=0
    # scales first: position changes never provoke KWin's re-layout
    while read -r n s p; do
        [[ -n \$n ]] || continue
        if (( qok )); then
            if ! seen_output "\$n"; then gone+=" \$n"; continue; fi
            check_scale "\$n" "\$s" && continue
        fi
        kscreen-doctor "output.\$n.scale.\$s" >/dev/null 2>&1 \\
            || warn "could not restore scale '\$s' of output '\$n' (set it manually in KDE display settings)"
    done < "\$BACKUP_FILE"
    sleep 1
    if (( qok )); then
        refresh_checked || qok=0
    fi
    # positions: only where they deviate (a scale change may have moved others)
    while read -r n s p; do
        [[ -n \$n ]] || continue
        [[ -n \$p ]] || continue
        if (( qok )); then
            seen_output "\$n" || continue
            check_pos "\$n" "\$p" && continue
        fi
        kscreen-doctor "output.\$n.position.\$p" >/dev/null 2>&1 \\
            || warn "could not restore position '\$p' of output '\$n' (set it manually in KDE display settings)"
    done < "\$BACKUP_FILE"
    if [[ -n \$gone ]]; then
        warn "outputs not connected any more (their saved state is discarded):\$gone"
    fi
    sleep 1
    if (( qok )); then
        refresh_checked || qok=0
    fi
    if (( qok )); then
        while read -r n s p; do
            [[ -n \$n ]] || continue
            seen_output "\$n" || continue
            bad=0
            if ! check_scale "\$n" "\$s"; then
                kscreen-doctor "output.\$n.scale.\$s" >/dev/null 2>&1 || true
                bad=1
            fi
            if [[ -n \$p ]] && ! check_pos "\$n" "\$p"; then
                kscreen-doctor "output.\$n.position.\$p" >/dev/null 2>&1 || true
                bad=1
            fi
            (( bad )) && retry=1
        done < "\$BACKUP_FILE"
        if (( retry )); then
            sleep 1
            refresh_checked || qok=0
            if (( qok )); then
                while read -r n s p; do
                    [[ -n \$n ]] || continue
                    seen_output "\$n" || continue
                    bad=0
                    check_scale "\$n" "\$s" || bad=1
                    if [[ -n \$p ]]; then
                        check_pos "\$n" "\$p" || bad=1
                    fi
                    if (( bad )); then
                        warn "restore did not stick for '\$n' (wanted scale \$s\${p:+ at \$p}, found \$(state_of "\$n")) - set it manually in KDE display settings"
                        finalbad=1
                    fi
                done < "\$BACKUP_FILE"
            fi
        fi
    fi
    if (( ! finalbad )) && (( watch )); then
        spawn_watcher
    fi
    rm -f "\$BACKUP_FILE"
    return 0
}

if [[ -f \$BACKUP_FILE ]]; then
    if command -v kscreen-doctor >/dev/null 2>&1; then
        warn "restoring display state left over from an unclean game exit"
        replay_backup nowatch
    else
        warn "display-state backup from an unclean game exit found, but kscreen-doctor is unavailable - it will be retried on the next launch"
    fi
fi

KS_DATA=""
if command -v kscreen-doctor >/dev/null 2>&1; then
    KS_DATA="\$(timeout 10 kscreen-doctor -o 2>/dev/null | python3 -c '
import sys, re
ansi = re.compile(r"\\x1b\\[[0-9;]*m")
mode = re.compile(r"[0-9]+:[0-9]+x[0-9]+@[0-9.]+[!*]*")
out = []
st = [None, False, False, None, 99, [], None, None, None]
def emit():
    name, en, co, scale, prio, modes, px, py, rot = st
    if name and en and co and scale is not None and modes:
        cur = None
        for m in modes:
            if "*" in m:
                cur = m
                break
        if cur:
            try:
                sc = float(scale)
            except ValueError:
                sys.exit(1)
            mm = re.match(r"[0-9]+:([0-9]+)x([0-9]+)@", cur)
            if mm:
                w = int(mm.group(1))
                h = int(mm.group(2))
                lw, lh = w, h
                if rot in (2, 8):
                    lw, lh = h, w
                pxs = px if px is not None else "-"
                pys = py if py is not None else "-"
                rs = str(rot) if rot is not None else "-"
                flag = "0" if sc == 1.0 else "1"
                out.append("\\t".join([name, scale, str(w), str(h), str(prio), flag, pxs, pys, rs, str(lw), str(lh)]))
    st[:] = [None, False, False, None, 99, [], None, None, None]
def modes_of(t):
    return [tok for tok in t.split() if mode.fullmatch(tok)]
for line in sys.stdin:
    line = ansi.sub("", line)
    t = line.strip()
    if not t:
        continue
    m = re.search(r"Output: [0-9]+ (\\S+)", line)
    if m:
        emit()
        st[0] = m.group(1)
        if re.search(r"\\bdisabled\\b", line):
            st[1] = False
        if re.search(r"disable unsupported", line):
            st[1] = True
        if re.search(r"\\benabled\\b", line):
            st[1] = True
        if re.search(r"\\bdisconnected\\b", line):
            st[2] = False
        if re.search(r"\\bconnected\\b", line):
            st[2] = True
        m = re.search(r"\\bpriority ([0-9]+)", line)
        if m:
            st[4] = int(m.group(1))
        m = re.search(r"Scale: ([0-9.]+)", line)
        if m:
            st[3] = m.group(1)
        m = re.search(r"Geometry: (-?[0-9]+),(-?[0-9]+)", line)
        if m:
            st[6] = m.group(1)
            st[7] = m.group(2)
        m = re.search(r"Rotation: ([0-9]+)", line)
        if m:
            st[8] = int(m.group(1))
        if "Modes:" in line:
            st[5] = modes_of(t)
        continue
    if t == "enabled" or t == "disable unsupported":
        st[1] = True
    elif t == "disabled":
        st[1] = False
    elif t == "connected":
        st[2] = True
    elif t == "disconnected":
        st[2] = False
    elif re.fullmatch(r"priority [0-9]+", t):
        st[4] = int(t.split()[1])
    elif t.startswith("Scale: "):
        st[3] = t.split()[1]
    elif t.startswith("Geometry: "):
        m = re.search(r"Geometry: (-?[0-9]+),(-?[0-9]+)", t)
        if m:
            st[6] = m.group(1)
            st[7] = m.group(2)
    elif t.startswith("Rotation: "):
        st[8] = int(t.split()[1])
    elif t.startswith("Modes:"):
        st[5] = modes_of(t)
emit()
if out:
    print("\\n".join(out))
' || true)"
fi

names=() scales=() mws=() mhs=() prios=() sflag=() posx=() posy=() rots=() lws=() lhs=()
if [[ -n \$KS_DATA ]]; then
    while IFS=\$'\\t' read -r n s w h p f x y r lw lh; do
        [[ -n \$n ]] || continue
        names+=("\$n") scales+=("\$s") mws+=("\$w") mhs+=("\$h") prios+=("\$p") sflag+=("\$f") posx+=("\$x") posy+=("\$y") rots+=("\$r") lws+=("\$lw") lhs+=("\$lh")
    done <<< "\$KS_DATA"
fi
scaled_idx=()
for i in "\${!names[@]}"; do
    if [[ \${sflag[\$i]} == 1 ]]; then
        scaled_idx+=("\$i")
    fi
done

target_w="" target_h="" target_i=-1
pick_target() {
    local i best=-1 area=0
    if [[ -n \$SCREEN ]]; then
        for i in "\${!names[@]}"; do
            if [[ \${names[\$i]} == "\$SCREEN" ]]; then
                best=\$i
                break
            fi
        done
        if (( best < 0 )); then
            warn "screen '\$SCREEN' not found - names come from 'kscreen-doctor -o' (e.g. eDP-1, DP-3)"
            return 1
        fi
    else
        for i in "\${!names[@]}"; do
            if [[ \${prios[\$i]} == 1 ]]; then
                best=\$i
                break
            fi
        done
        if (( best < 0 )); then
            for i in "\${!names[@]}"; do
                if (( \${mws[\$i]} * \${mhs[\$i]} > area )); then
                    area=\$(( \${mws[\$i]} * \${mhs[\$i]} ))
                    best=\$i
                fi
            done
        fi
        if (( best < 0 )); then
            warn "no usable screen found; starting normally"
            return 1
        fi
    fi
    target_w="\${mws[\$best]}"
    target_h="\${mhs[\$best]}"
    target_i="\$best"
    return 0
}

start_gamescope() {
    if ! command -v gamescope >/dev/null 2>&1; then
        warn "gamescope is not installed (see TROUBLESHOOTING.md 'Fix A' for the build recipe); starting normally"
        return 1
    fi
    if [[ -z \$KS_DATA ]]; then
        warn "cannot determine the display state (KDE's kscreen-doctor missing or its output unreadable); starting normally"
        return 1
    fi
    pick_target || return 1
    exec gamescope -W "\$target_w" -H "\$target_h" -w "\$target_w" -h "\$target_h" -f -- "\$WINE_BIN" Anno4.exe \$ARGS
}

start_toggle() {
    if [[ -z \$KS_DATA ]]; then
        warn "cannot determine the display state (KDE's kscreen-doctor missing or its output unreadable); starting normally"
        return 1
    fi
    if (( \${#scaled_idx[@]} == 0 )); then
        warn "no scaled screens detected - nothing to toggle; starting normally"
        return 1
    fi
    local i j have_geom=1 collide=0 maxright=0 bad=0 attempt=0 polls=0 unreadable=0
    local planx=() plany=() moved=()
    for i in "\${!names[@]}"; do
        if [[ \${posx[\$i]} == - || \${posy[\$i]} == - || \${rots[\$i]} == - ]]; then
            have_geom=0
        fi
    done
    if (( have_geom )); then
        for i in "\${!names[@]}"; do
            planx+=("\${posx[\$i]}")
            plany+=("\${posy[\$i]}")
        done
        if ! pick_target; then
            warn "anchoring on '\${names[0]}' instead"
            target_i=0
        fi
        maxright=\$(( planx[target_i] + lws[target_i] ))
        for i in "\${!names[@]}"; do
            if [[ \$i == "\$target_i" ]]; then
                continue
            fi
            collide=0
            for j in "\${!names[@]}"; do
                if (( j == target_i || j < i )); then
                    if (( planx[i] < planx[j] + lws[j] && planx[j] < planx[i] + lws[i] \\
                          && plany[i] < plany[j] + lhs[j] && plany[j] < plany[i] + lhs[i] )); then
                        collide=1
                        break
                    fi
                fi
            done
            if (( collide )); then
                planx[i]=\$maxright
                plany[i]=\${plany[target_i]}
                moved+=("\$i")
            fi
            if (( planx[i] + lws[i] > maxright )); then
                maxright=\$(( planx[i] + lws[i] ))
            fi
        done
    fi
    : > "\$BACKUP_FILE"
    for i in "\${!names[@]}"; do
        if [[ \${posx[\$i]} != - ]]; then
            printf '%s %s %s,%s\n' "\${names[\$i]}" "\${scales[\$i]}" "\${posx[\$i]}" "\${posy[\$i]}" >> "\$BACKUP_FILE"
        else
            printf '%s %s\n' "\${names[\$i]}" "\${scales[\$i]}" >> "\$BACKUP_FILE"
        fi
    done
    printf '%s session start\n' "\$(date '+%F %T')" >> "\$GAME_HOME/.display-state-watch.log" 2>/dev/null || true
    # move colliding screens out of the way BEFORE growing them - a scale
    # change on an overlapping layout makes KWin re-layout every screen
    # canonically (primary output at 0,0, the rest stacked to its right);
    # kscreen-doctor has been observed to crash on this machine, so every
    # op gets one retry before it counts as a failure
    for i in "\${moved[@]}"; do
        kscreen-doctor "output.\${names[\$i]}.position.\${planx[\$i]},\${plany[\$i]}" \\
            || { sleep 1; kscreen-doctor "output.\${names[\$i]}.position.\${planx[\$i]},\${plany[\$i]}"; } \\
            || { warn "failed to reposition '\${names[\$i]}' - restoring the previous state"; replay_backup; return 1; }
    done
    for i in "\${scaled_idx[@]}"; do
        kscreen-doctor "output.\${names[\$i]}.scale.1" \\
            || { sleep 1; kscreen-doctor "output.\${names[\$i]}.scale.1"; } \\
            || { warn "failed to unscale '\${names[\$i]}' - restoring the previous state"; replay_backup; return 1; }
    done
    # KWin re-arranges the outputs ~1 s after ANY scale change, no matter
    # what we planned (observed on Plasma 6.6: primary output at 0,0, the
    # rest stacked to its right). The game only needs scale 1 and no
    # overlapping screens, so wait for the layout to settle and accept
    # whatever arrangement results; the exit heal puts the exact saved
    # desktop back.
    polls=\${ANNO_START_POLLS:-4}
    bad=1
    unreadable=0
    while (( attempt < polls )); do
        attempt=\$(( attempt + 1 ))
        sleep 2
        if ! refresh_checked quiet; then
            if (( ! unreadable )); then
                warn "could not re-read the display state (kscreen-doctor failed); still trying"
            fi
            unreadable=1
            bad=1
            continue
        fi
        unreadable=0
        bad=0
        for i in "\${scaled_idx[@]}"; do
            if ! check_scale "\${names[\$i]}" 1; then
                kscreen-doctor "output.\${names[\$i]}.scale.1" >/dev/null 2>&1 || true
                bad=1
            fi
        done
        if any_overlap; then
            for i in "\${moved[@]}"; do
                kscreen-doctor "output.\${names[\$i]}.position.\${planx[\$i]},\${plany[\$i]}" >/dev/null 2>&1 || true
            done
            bad=1
        fi
        (( bad )) || break
    done
    if (( bad )); then
        # last chance: one more read - and it gives the warnings below
        # up-to-date "found" values instead of pre-re-send ones
        sleep 2
        if refresh_checked quiet; then
            unreadable=0
            bad=0
            for i in "\${scaled_idx[@]}"; do
                check_scale "\${names[\$i]}" 1 || bad=1
            done
            if any_overlap; then
                bad=1
            fi
        else
            unreadable=1
        fi
    fi
    if (( bad )); then
        if (( unreadable )); then
            warn "could not verify the display state - restoring the display state and starting normally"
        else
            for i in "\${scaled_idx[@]}"; do
                if ! check_scale "\${names[\$i]}" 1; then
                    warn "display change did not stick for '\${names[\$i]}' (found \$(state_of "\${names[\$i]}")) - restoring the display state and starting normally"
                fi
            done
            if any_overlap; then
                warn "screens still overlap after \$polls attempts - restoring the display state and starting normally"
            fi
        fi
        replay_backup
        return 1
    fi
    trap 'replay_backup' EXIT
    trap 'exit 130' INT TERM
    sleep 1
    "\$WINE_BIN" Anno4.exe \$ARGS
    exit 0
}

case "\$MODE" in
    gamescope) start_gamescope || run_plain ;;
    toggle) start_toggle || run_plain ;;
    auto)
        if [[ -n \$KS_DATA ]]; then
            if (( \${#scaled_idx[@]} > 0 )); then
                if command -v gamescope >/dev/null 2>&1; then
                    start_gamescope || run_plain
                else
                    start_toggle || run_plain
                fi
            else
                run_plain
            fi
        elif command -v kscreen-doctor >/dev/null 2>&1; then
            warn "KDE display state unreadable (kscreen-doctor present but its output could not be parsed); starting normally"
            run_plain
        else
            run_plain
        fi ;;
esac
EOF
    chmod +x "$file"
}

remove_shadow_menu_entries() {
    local shadows=() f
    while IFS= read -r -d '' f; do
        case "$(basename "$f")" in
            anno1404.desktop|anno1404-venice.desktop) continue ;;
        esac
        if grep -q "start-anno1404" "$f" 2>/dev/null; then
            shadows+=("$f")
        fi
    done < <(find "$HOME/.local/share/applications" -name '*.desktop' -print0 2>/dev/null)
    (( ${#shadows[@]} > 0 )) || return 0
    warn "found menu entries that override the installer's (e.g. created by KDE's 'Edit Application' dialog):"
    printf '    %s\n' "${shadows[@]}"
    if confirm_ "Delete them so the installer's menu entries take effect?"; then
        if rm -f "${shadows[@]}"; then
            printf '  shadow entries removed\n'
        else
            warn "could not remove all shadow entries (continuing)"
        fi
    else
        warn "keeping them - the menu may keep launching stale launcher paths"
    fi
}

create_launchers() {
    info "Creating launchers and menu entries"
    local vargs icon
    vargs="$(venice_args)"

    mkdir -p "$GAME_HOME"
    gen_launcher "$GAME_HOME/start-anno1404.sh" ""
    gen_launcher "$GAME_HOME/start-anno1404-venice.sh" "$vargs"
    printf '  Launchers: %s/start-anno1404.sh, %s/start-anno1404-venice.sh\n' "$GAME_HOME" "$GAME_HOME"

    if [[ "$(cd -P "$REPO_DIR" && pwd)" != "$(cd -P "$GAME_HOME" && pwd)" ]]; then
        rm -f "$REPO_DIR/start-anno1404.sh" "$REPO_DIR/start-anno1404-venice.sh" \
            || warn "could not remove legacy launchers in '$REPO_DIR' (continuing)"
    fi

    icon="$(extract_icon || true)"
    [[ -n $icon ]] || icon=applications-games

    mkdir -p "$HOME/.local/share/applications"
    cat > "$HOME/.local/share/applications/anno1404.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=ANNO 1404
Comment=Anno 1404 Königsedition (Wine)
Comment[de]=Anno 1404 Königsedition (Wine)
Exec="$GAME_HOME/start-anno1404.sh"
Icon=$icon
Categories=Game;StrategyGame;
Actions=gamescope;toggle;

[Desktop Action gamescope]
Name=Start with gamescope
Name[de]=Mit gamescope starten
Exec="$GAME_HOME/start-anno1404.sh" --gamescope

[Desktop Action toggle]
Name=Start with display unscaled
Name[de]=Ohne Bildschirmskalierung starten
Exec="$GAME_HOME/start-anno1404.sh" --toggle
EOF
    cat > "$HOME/.local/share/applications/anno1404-venice.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=ANNO 1404 Venice
Comment=Anno 1404 Königsedition - Venice add-on (Wine)
Comment[de]=Anno 1404 Königsedition - Venedig-Erweiterung (Wine)
Exec="$GAME_HOME/start-anno1404-venice.sh"
Icon=$icon
Categories=Game;StrategyGame;
Actions=gamescope;toggle;

[Desktop Action gamescope]
Name=Start with gamescope
Name[de]=Mit gamescope starten
Exec="$GAME_HOME/start-anno1404-venice.sh" --gamescope

[Desktop Action toggle]
Name=Start with display unscaled
Name[de]=Ohne Bildschirmskalierung starten
Exec="$GAME_HOME/start-anno1404-venice.sh" --toggle
EOF
    printf '  Menu entries created (~/.local/share/applications/anno1404*.desktop)\n'
    remove_shadow_menu_entries
}

summary() {
    info "Done"
    cat <<EOF
  Game:        $GAME_DIR
  Wine prefix: $PREFIX
  Wine:        ${WINE_VERSION:-unknown}
EOF
    if [[ ${PATCHED:-0} == 1 ]]; then
        printf '  Patches:     Koenigsedition 3.1 applied -> Tages DRM removed (no DVD, no activation)\n'
    else
        printf '  Patches:     NOT completed - Tages DRM still active! Re-run ./install.sh to retry\n'
    fi
    if [[ ${LAA_OK:-0} == 1 ]]; then
        printf '  LAA:         enabled on Anno4.exe (4 GB address space)\n'
    else
        printf '  LAA:         NOT set - game runs with a 2 GB memory ceiling\n'
    fi
    cat <<EOF
  Saves:       ~/Documents/Anno 1404*/Savegames
  Config:      in-prefix %APPDATA%/Ubisoft/Anno1404*

  First launch: run $GAME_HOME/start-anno1404.sh (or the KDE menu entry) once.
  Expect a black screen for a few seconds while the shader cache builds.
EOF
}

preflight
ensure_packages
update_prefix
load_state
ensure_game
apply_patches
apply_laa
create_launchers
summary
