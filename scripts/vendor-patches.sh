#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PATCH_DIR="$REPO_DIR/patches"
UA="Mozilla/5.0 (X11; Linux x86_64; rv:132.0) Gecko/20100101 Firefox/132.0"
BASE_URL="https://www.patches-scrolls.com"
ZIP_NAME="anno1404_goldedition_3.1.zip"
EXE_NAME="anno1404_goldedition_3.1.exe"
PINNED_SHA256="73f11a37960747930cc74f596b489675371f0903be278ea215e6cc7b840ce7c2"

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

command -v curl >/dev/null 2>&1 || die "curl required"
command -v unzip >/dev/null 2>&1 || die "unzip required"
command -v sha256sum >/dev/null 2>&1 || die "sha256sum required"

mkdir -p "$PATCH_DIR"

if [[ ! -f "$PATCH_DIR/$ZIP_NAME" ]]; then
    printf 'downloading %s ...\n' "$ZIP_NAME"
    curl -sL --fail -A "$UA" -c "$PATCH_DIR/.cookies" "$BASE_URL/dl.php?file=$ZIP_NAME" -o /dev/null
    curl -sL --fail -A "$UA" -b "$PATCH_DIR/.cookies" -e "$BASE_URL/dl.php?file=$ZIP_NAME" \
         -o "$PATCH_DIR/$ZIP_NAME" "$BASE_URL/getfile.php?file=$ZIP_NAME&mirror=1"
fi

if ! unzip -o -j "$PATCH_DIR/$ZIP_NAME" "$EXE_NAME" -d "$PATCH_DIR"; then
    rm -f "$PATCH_DIR/$ZIP_NAME"
    die "unzip failed - removed the broken $ZIP_NAME, re-run to retry the download"
fi
rm -f "$PATCH_DIR/$ZIP_NAME" "$PATCH_DIR/.cookies"

actual="$(sha256sum "$PATCH_DIR/$EXE_NAME" | awk '{print $1}')"
if [[ "$actual" != "$PINNED_SHA256" ]]; then
    rm -f "$PATCH_DIR/$EXE_NAME"
    die "sha256 mismatch for $EXE_NAME (got $actual) - download corrupted or the mirror file changed; SHA256SUMS left untouched"
fi

( cd "$PATCH_DIR" && sha256sum *.exe > SHA256SUMS )
printf 'done:\n'
cat "$PATCH_DIR/SHA256SUMS"
