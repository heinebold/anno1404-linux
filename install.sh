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
    info "Checking host packages (WineHQ wine, winetricks, cabextract, icoutils, unzip; gamescope optional)"
    if (( SKIP_PACKAGES )); then
        warn "skipping package installation (--skip-packages)"
    else
        local missing=()
        for cmd in winetricks cabextract unzip; do
            command -v "$cmd" >/dev/null 2>&1 || missing+=("$cmd")
        done
        command -v wrestool >/dev/null 2>&1 && command -v icotool >/dev/null 2>&1 || missing+=(icoutils)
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

warn() { printf 'ANNO 1404 launcher: %s\n' "\$*" >&2; }

MODE="\${1:-auto}"
MODE="\${MODE#--}"
case "\$MODE" in
    gamescope|toggle|auto) ;;
    *) warn "unknown option '\${1}' (supported: --gamescope, --toggle); starting normally" ;;
esac

if [[ -z \${WAYLAND_DISPLAY:-} ]]; then
    [[ "\$MODE" == auto ]] || warn "X11 session: no Wayland scaling here, display workarounds are not needed"
    exec "\$WINE_BIN" Anno4.exe \$ARGS
fi

GS_SPEC=""
if [[ -r "\$GAME_HOME/anno1404-gamescope.conf" ]]; then
    IFS= read -r GS_SPEC < "\$GAME_HOME/anno1404-gamescope.conf" || true
    GS_SPEC="\${GS_SPEC//[[:space:]]/}"
    if [[ ! "\$GS_SPEC" =~ ^[0-9]+x[0-9]+\$ ]]; then
        warn "invalid anno1404-gamescope.conf '\$GS_SPEC' (expected WIDTHxHEIGHT, e.g. 3440x1440); starting normally"
        GS_SPEC=""
    fi
fi

TOGGLE_OUT="" TOGGLE_SCALE=""
if [[ -r "\$GAME_HOME/anno1404-display-toggle.conf" ]]; then
    read -r TOGGLE_OUT TOGGLE_SCALE < "\$GAME_HOME/anno1404-display-toggle.conf" || true
    TOGGLE_OUT="\${TOGGLE_OUT//[[:space:]]/}"
    TOGGLE_SCALE="\${TOGGLE_SCALE//[[:space:]]/}"
    if [[ ! "\$TOGGLE_OUT" =~ ^[A-Za-z0-9_-]+\$ || ! "\$TOGGLE_SCALE" =~ ^[0-9]+(\.[0-9]+)?\$ ]]; then
        warn "invalid anno1404-display-toggle.conf '\$TOGGLE_OUT \$TOGGLE_SCALE' (expected: OUTPUT SCALE, e.g. 'eDP-1 1.75'); starting normally"
        TOGGLE_OUT=""
    fi
fi

start_gamescope() {
    if [[ -z "\$GS_SPEC" ]]; then
        warn "no valid anno1404-gamescope.conf in \$GAME_HOME (e.g. 'echo 3440x1440 > \$GAME_HOME/anno1404-gamescope.conf'); starting normally"
        return 1
    fi
    command -v gamescope >/dev/null 2>&1 || { warn "gamescope is not installed (see TROUBLESHOOTING.md 'Fix A' for the build recipe); starting normally"; return 1; }
    local w="\${GS_SPEC%x*}" h="\${GS_SPEC#*x}"
    exec gamescope -W "\$w" -H "\$h" -w "\$w" -h "\$h" -f -- "\$WINE_BIN" Anno4.exe \$ARGS
}

start_toggle() {
    if [[ -z "\$TOGGLE_OUT" ]]; then
        warn "no valid anno1404-display-toggle.conf in \$GAME_HOME (e.g. 'echo \"eDP-1 1.75\" > \$GAME_HOME/anno1404-display-toggle.conf'); starting normally"
        return 1
    fi
    command -v kscreen-doctor >/dev/null 2>&1 || { warn "kscreen-doctor not found (KDE only); starting normally"; return 1; }
    if ! kscreen-doctor "output.\$TOGGLE_OUT.scale.1"; then
        warn "kscreen-doctor failed for output '\$TOGGLE_OUT' (name from 'kscreen-doctor -o'?); starting normally"
        return 1
    fi
    trap 'kscreen-doctor "output.\$TOGGLE_OUT.scale.\$TOGGLE_SCALE" >/dev/null 2>&1 || true' EXIT
    trap 'exit 130' INT TERM
    sleep 1
    "\$WINE_BIN" Anno4.exe \$ARGS
    exit 0
}

case "\$MODE" in
    gamescope) start_gamescope || exec "\$WINE_BIN" Anno4.exe \$ARGS ;;
    toggle)    start_toggle || exec "\$WINE_BIN" Anno4.exe \$ARGS ;;
    *)         if [[ -n "\$GS_SPEC" ]]; then
                   start_gamescope || exec "\$WINE_BIN" Anno4.exe \$ARGS
               elif [[ -n "\$TOGGLE_OUT" ]]; then
                   start_toggle || exec "\$WINE_BIN" Anno4.exe \$ARGS
               else
                   exec "\$WINE_BIN" Anno4.exe \$ARGS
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
Exec="$GAME_HOME/start-anno1404.sh"
Icon=$icon
Categories=Game;StrategyGame;
Actions=gamescope;toggle;

[Desktop Action gamescope]
Name=Start with gamescope
Exec="$GAME_HOME/start-anno1404.sh" --gamescope

[Desktop Action toggle]
Name=Start with display unscaled
Exec="$GAME_HOME/start-anno1404.sh" --toggle
EOF
    cat > "$HOME/.local/share/applications/anno1404-venice.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=ANNO 1404 Venice
Comment=Anno 1404 Königsedition - Venice add-on (Wine)
Exec="$GAME_HOME/start-anno1404-venice.sh"
Icon=$icon
Categories=Game;StrategyGame;
Actions=gamescope;toggle;

[Desktop Action gamescope]
Name=Start with gamescope
Exec="$GAME_HOME/start-anno1404-venice.sh" --gamescope

[Desktop Action toggle]
Name=Start with display unscaled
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
