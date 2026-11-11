#!/bin/bash
# Rilis APK COCO ke GitHub Releases (owner 2026-11-10).
#   bash tool/release_github.sh <akun/repo> [min_build] ["catatan rilis"]
# Versi diambil dari pubspec.yaml (naikkan dulu + lib/app_update.dart appVersion/appBuild).
# Asset: coco.apk + version.json. App cek .../releases/latest/download/version.json.
set -euo pipefail
cd "$(dirname "$0")/.."
REPO=${1:?akun/repo}; MIN=${2:-0}; NOTES=${3:-}
[ -f android/key.properties ] || { echo "android/key.properties tidak ada: jalankan tool/make_release_key.sh dulu"; exit 1; }
V=$(grep -E '^version:' pubspec.yaml | awk '{print $2}'); VER=${V%+*}; BUILD=${V#*+}
grep -q "appVersion = '$VER'" lib/app_update.dart && grep -q "appBuild = $BUILD;" lib/app_update.dart \
  || { echo "lib/app_update.dart tidak sama dengan pubspec ($V)"; exit 1; }
BASE="https://github.com/$REPO/releases/latest/download"
flutter test
flutter build apk --release --dart-define=COCO_UPDATE_URL="$BASE"
OUT=build/gh_release; rm -rf "$OUT"; mkdir -p "$OUT"
cp build/app/outputs/flutter-apk/app-release.apk "$OUT/coco.apk"
python3 - "$VER" "$BUILD" "$MIN" "$NOTES" "https://github.com/$REPO/releases/download/v$VER/coco.apk" > "$OUT/version.json" <<'EOF'
import json, sys
v, b, m, n, url = sys.argv[1:]
print(json.dumps({'version': v, 'build': int(b), 'min_build': int(m), 'apk_url': url, 'notes': n}))
EOF
cat "$OUT/version.json"
gh release create "v$VER" "$OUT/coco.apk" "$OUT/version.json" --repo "$REPO" --title "COCO $VER" --notes "${NOTES:-COCO $VER}"
curl -sL "$BASE/version.json"; echo
