#!/usr/bin/env bash
set -euo pipefail

GAME_HOME="${ANNO1404_HOME:-$HOME/Games/Anno1404}"
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

die() { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }
info() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
confirm() {
    local answer
    printf '%s [y/N] ' "$*"
    read -r answer
    [[ $answer == "y" || $answer == "Y" || $answer == "j" || $answer == "J" ]]
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --home) [[ $# -ge 2 ]] || die "--home requires a path"; GAME_HOME="$2"; shift 2 ;;
        *) die "unknown option: $1 (supported: --home PATH)" ;;
    esac
done

remove_menu_entries() {
    rm -f "$HOME/.local/share/applications/anno1404.desktop" \
          "$HOME/.local/share/applications/anno1404-venice.desktop"
    local f
    while IFS= read -r -d '' f; do
        case "$(basename "$f")" in
            anno1404.desktop|anno1404-venice.desktop) continue ;;
        esac
        if grep -q "start-anno1404" "$f" 2>/dev/null; then
            rm -f "$f"
            printf '  removed shadow menu entry %s\n' "$f"
        fi
    done < <(find "$HOME/.local/share/applications" -name '*.desktop' -print0 2>/dev/null)
}

[[ $EUID -eq 0 ]] && die "do not run this script as root"

info "Removing menu entries"
remove_menu_entries

if [[ -d "$GAME_HOME" ]]; then
    if [[ "$GAME_HOME" == "$HOME" || "$GAME_HOME" == "/" ]]; then
        die "refusing to delete '$GAME_HOME' - it does not look like a dedicated Anno 1404 directory"
    fi
    if [[ ! -d "$GAME_HOME/prefix" && ! -f "$GAME_HOME/install-state.env" ]]; then
        die "refusing to delete '$GAME_HOME' - no prefix/ and no install-state.env found (not an Anno 1404 install? use ANNO1404_HOME/--home to point at the right directory)"
    fi
    game_phys="$(cd -P "$GAME_HOME" && pwd)"
    if [[ "$game_phys" == "/" || "$game_phys" == "//" ]]; then
        die "refusing to delete '$GAME_HOME' - it resolves to the filesystem root"
    fi
    repo_phys="$(cd -P "$REPO_DIR" && pwd)"
    case $repo_phys in
        "$game_phys"|"$game_phys"/*)
            die "refusing to delete '$GAME_HOME' - it contains this repository ('$repo_phys'); deleting it would lose the patch cache and installer. Remove the game files manually instead." ;;
    esac
    if confirm "Delete game, Wine prefix and saves under '$GAME_HOME'?"; then
        rm -rf "$GAME_HOME"
        printf '  removed %s\n' "$GAME_HOME"
    else
        printf '  kept %s (saves live in ~/Documents/Anno 1404* if you want to back them up)\n' "$GAME_HOME"
    fi
else
    printf '  no game directory at %s (was it installed with --home/ANNO1404_HOME elsewhere?)\n' "$GAME_HOME"
fi

for f in "$REPO_DIR/start-anno1404.sh" "$REPO_DIR/start-anno1404-venice.sh"; do
    if [[ -f $f ]]; then
        rm -f "$f"
        printf '  removed %s\n' "$f"
    fi
done

info "Uninstall finished (patch cache in $REPO_DIR/patches was kept)"
printf '  (WineHQ packages and the WineHQ apt repository are system-wide and were left in place; remove them with apt if unwanted)\n'
