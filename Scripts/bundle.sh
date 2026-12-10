#!/bin/bash
# Assembles Sources into a double-clickable "Duo Commander.app".
#
# A plain SwiftPM executable has no Info.plist, which means no proper app
# identity: no dock icon, no stable bundle ID for macOS to attach file-access
# permissions to. Wrapping the binary in a bundle fixes both.
set -euo pipefail

cd "$(dirname "$0")/.."

CONFIGURATION="${1:-release}"
APP_NAME="Duo Commander"
APP_DIR="build/${APP_NAME}.app"

echo "==> Building (${CONFIGURATION})"
swift build -c "$CONFIGURATION" --product DuoCommander

BIN_PATH="$(swift build -c "$CONFIGURATION" --show-bin-path)/DuoCommander"
if [[ ! -x "$BIN_PATH" ]]; then
	echo "error: binary not found at $BIN_PATH" >&2
	exit 1
fi

echo "==> Assembling ${APP_DIR}"
rm -rf "$APP_DIR"
mkdir -p "${APP_DIR}/Contents/MacOS" "${APP_DIR}/Contents/Resources"
cp "$BIN_PATH" "${APP_DIR}/Contents/MacOS/DuoCommander"
cp Resources/Info.plist "${APP_DIR}/Contents/Info.plist"

# The icon. Generated from icon.png by Scripts/make-icon.py and checked in, so
# building the app needs no Python; regenerate it after replacing the artwork.
if [[ -f Resources/AppIcon.icns ]]; then
	cp Resources/AppIcon.icns "${APP_DIR}/Contents/Resources/AppIcon.icns"
else
	echo "warning: Resources/AppIcon.icns missing; run Scripts/make-icon.py" >&2
fi

# Signing decides whether macOS remembers folder permissions.
#
# Access to Desktop, Documents, Downloads and removable volumes is granted per
# app, and macOS identifies the app by its code signature. An ad-hoc signature
# identifies it by the hash of the binary, which changes on every build — so
# every rebuild looks like a brand new app and every folder is asked about
# again. Signing with a certificate makes the identity
# "this bundle ID, signed by this certificate", which survives rebuilds, so the
# permissions are granted once.
#
# Any certificate works; an Apple Development one from Xcode is the usual
# thing to have lying around. Override with DUO_SIGN_IDENTITY, or pass "-" to
# force ad-hoc.
IDENTITY="${DUO_SIGN_IDENTITY:-}"
if [[ -z "$IDENTITY" ]]; then
	IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
		| awk -F'"' '/"(Developer ID Application|Apple Development|Mac Developer)/ { print $2; exit }')"
fi

if [[ -n "$IDENTITY" && "$IDENTITY" != "-" ]]; then
	echo "==> Signing as: ${IDENTITY}"
	if ! codesign --force --sign "$IDENTITY" "$APP_DIR"; then
		echo "warning: signing failed; falling back to ad-hoc" >&2
		codesign --force --sign - "$APP_DIR" || true
	fi
else
	echo "==> Signing (ad-hoc)"
	echo "    note: macOS will re-ask for Desktop/Documents/Downloads access" >&2
	echo "    after every build. See README (Folder permissions) for the fix." >&2
	codesign --force --sign - "$APP_DIR" 2>/dev/null \
		|| echo "warning: ad-hoc signing failed; the app will still run" >&2
fi

# The requirement printed here is what macOS stores alongside a permission
# grant. If it mentions `cdhash`, the grant will not survive the next build.
echo "==> Identity"
codesign --display --requirements - "$APP_DIR" 2>&1 | sed -n 's/^designated => /    /p'

echo "==> Done: ${APP_DIR}"
echo "    open \"${APP_DIR}\""
