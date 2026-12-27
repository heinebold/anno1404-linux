#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PATCH_DIR="$REPO_DIR/patches"
UA="Mozilla/5.0 (X11; Linux; x86_64; rv:132.0) Gecko/20100101 Firefox/132.0"
BASE_URL="https://www.patches-scrolls.com"
ZIP_NAME="anno1404_goldedition_3.1.zip"
EXE_NAME="anno1404_goldedition_3.1.exe"

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

# single source of truth for the checksum: the tracked patches/SHA256SUMS
PINNED_SHA256="$(awk -v f="$EXE_NAME" '$2==f {print $1}' "$PATCH_DIR/SHA256SUMS" 2>/dev/null || true)"
[[ -n "$PINNED_SHA256" ]] || die "no checksum for $EXE_NAME in $PATCH_DIR/SHA256SUMS"

command -v unzip >/dev/null 2>&1 || die "unzip required"
command -v sha256sum >/dev/null 2>&1 || die "sha256sum required"
command -v curl >/dev/null 2>&1 || command -v wget >/dev/null 2>&1 || die "curl or wget required"

# a manually placed, checksum-valid exe satisfies the cache - no download
if [[ -f "$PATCH_DIR/$EXE_NAME" ]] \
   && [[ "$(sha256sum "$PATCH_DIR/$EXE_NAME" | awk '{print $1}')" == "$PINNED_SHA256" ]]; then
    printf 'already cached: %s  %s\n' "$PINNED_SHA256" "$EXE_NAME"
    exit 0
fi

# fetch URL DEST [REFERER] using curl or wget (whichever is installed);
# session cookies go through a shared Netscape cookie jar so the
# dl.php -> getfile.php download dance works with either tool.
fetch() {
    local url="$1" dest="$2" referer="${3:-}"
    if command -v curl >/dev/null 2>&1; then
        if [[ -n $referer ]]; then
            curl -sL --fail -A "$UA" -b "$PATCH_DIR/.cookies" -e "$referer" -o "$dest" "$url"
        else
            curl -sL --fail -A "$UA" -c "$PATCH_DIR/.cookies" -o "$dest" "$url"
        fi
    else
        if [[ -n $referer ]]; then
            wget -q --user-agent="$UA" --load-cookies "$PATCH_DIR/.cookies" --referer="$referer" -O "$dest" "$url"
        else
            wget -q --user-agent="$UA" --save-cookies "$PATCH_DIR/.cookies" --keep-session-cookies -O "$dest" "$url"
        fi
    fi
}

mkdir -p "$PATCH_DIR"
cleanup() { rm -f "$PATCH_DIR/.cookies" "$PATCH_DIR/$ZIP_NAME"; }
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

if [[ ! -f "$PATCH_DIR/$ZIP_NAME" ]]; then
    printf 'downloading %s ...\n' "$ZIP_NAME"
    ok=0
    for mirror in 1 2 3; do
        # each attempt gets a fresh session (dl.php) before pulling the file
        if fetch "$BASE_URL/dl.php?file=$ZIP_NAME" /dev/null \
           && fetch "$BASE_URL/getfile.php?file=$ZIP_NAME&mirror=$mirror" "$PATCH_DIR/$ZIP_NAME" "$BASE_URL/dl.php?file=$ZIP_NAME" \
           && [[ -s "$PATCH_DIR/$ZIP_NAME" ]] \
           && unzip -tq "$PATCH_DIR/$ZIP_NAME" >/dev/null 2>&1; then
            ok=1
            break
        fi
        rm -f "$PATCH_DIR/$ZIP_NAME" "$PATCH_DIR/.cookies"
    done
    if [[ $ok -ne 1 ]]; then
        die "download failed on all mirrors - patches-scrolls.com may be down or the file was removed; place $EXE_NAME into $PATCH_DIR manually and re-run"
    fi
fi

if ! unzip -o -j "$PATCH_DIR/$ZIP_NAME" "$EXE_NAME" -d "$PATCH_DIR"; then
    rm -f "$PATCH_DIR/$ZIP_NAME" "$PATCH_DIR/$EXE_NAME"
    die "unzip failed - removed the broken $ZIP_NAME, re-run to retry the download"
fi
rm -f "$PATCH_DIR/$ZIP_NAME" "$PATCH_DIR/.cookies"

actual="$(sha256sum "$PATCH_DIR/$EXE_NAME" | awk '{print $1}')"
if [[ "$actual" != "$PINNED_SHA256" ]]; then
    rm -f "$PATCH_DIR/$EXE_NAME"
    die "sha256 mismatch for $EXE_NAME (got $actual) - download corrupted or the mirror file changed; place a trusted copy into $PATCH_DIR manually and re-run"
fi

printf 'done: %s  %s\n' "$actual" "$EXE_NAME"
