#!/bin/bash
# Builds Train and installs it on a connected iPhone. Run on a Mac with Xcode, signed in to your
# Apple Developer account (Xcode > Settings > Accounts). The iPhone needs Developer Mode on and must be
# paired with this Mac (plug it in once, tap Trust).
set -euo pipefail
cd "$(dirname "$0")"

command -v xcodegen >/dev/null || brew install xcodegen

TEAM="${TRAIN_TEAM_ID:-}"
if [ -z "$TEAM" ]; then
  TEAM=$(security find-certificate -c "Apple Development" -p 2>/dev/null \
    | openssl x509 -noout -subject 2>/dev/null | sed -n 's/.*OU *= *\([A-Z0-9]\{10\}\).*/\1/p' | head -1 || true)
fi
[ -n "$TEAM" ] || { echo "No Apple Development certificate found. In Xcode > Settings > Accounts, sign in, then Manage Certificates > + > Apple Development. Or set TRAIN_TEAM_ID to your 10-character Apple team ID."; exit 1; }
export TRAIN_TEAM_ID="$TEAM"

xcodegen generate
xcodebuild -project Train.xcodeproj -scheme Train -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath build \
  -allowProvisioningUpdates DEVELOPMENT_TEAM="$TEAM" build

APP=build/Build/Products/Release-iphoneos/Train.app
DEVICE="${TRAIN_DEVICE:-$(xcrun devicectl list devices 2>/dev/null | awk '/iPhone/ && /(available|connected)/ {for(i=1;i<=NF;i++) if($i ~ /^[0-9A-F]{8}-/) {print $i; exit}}')}"
[ -n "$DEVICE" ] || { echo "Built $APP. No paired iPhone found: set TRAIN_DEVICE or install from Xcode."; exit 0; }
xcrun devicectl device install app --device "$DEVICE" "$APP"
echo "Installed Train on $DEVICE"
