#!/bin/bash
# Rilis APK COCO ke GitHub Releases (owner 2026-11-10).
#   bash tool/release_github.sh <akun/repo> [min_build] ["catatan rilis"]
# Versi diambil dari pubspec.yaml (naikkan dulu + lib/app_update.dart appVersion/appBuild).
#   ATURAN VERSI (owner 2026-11-20): versi hanya naik untuk perubahan besar & setelah owner konfirmasi.
#   Untuk perubahan kecil tidak usah naikkan versi — script ini otomatis meng-REPLACE aset rilis yang
#   sudah ada (tag versi sama, `gh release upload --clobber`) supaya tidak menumpuk rilis baru.
# Asset: coco.apk + version.json. App cek .../releases/latest/download/version.json.
set -euo pipefail
cd "$(dirname "$0")/.."
REPO=${1:?akun/repo}; MIN=${2:-0}; NOTES=${3:-}
[ -f android/key.properties ] || { echo "android/key.properties tidak ada: jalankan tool/make_release_key.sh dulu"; exit 1; }
V=$(grep -E '^version:' pubspec.yaml | awk '{print $2}'); VER=${V%+*}; BUILD=${V#*+}
grep -q "appVersion = '$VER'" lib/app_update.dart && grep -q "appBuild = $BUILD;" lib/app_update.dart \
  || { echo "lib/app_update.dart tidak sama dengan pubspec ($V)"; exit 1; }
BASE="https://github.com/$REPO/releases/latest/download"
PROD_API="https://noco-scm.beraucoal.co.id/api"
flutter test
# APK rilis WAJIB menembak produksi; staging hanya lewat mode demo (kode akses).
flutter build apk --release --dart-define=API_BASE="$PROD_API" --dart-define=COCO_UPDATE_URL="$BASE"
OUT=build/gh_release; rm -rf "$OUT"; mkdir -p "$OUT"
cp build/app/outputs/flutter-apk/app-release.apk "$OUT/coco.apk"
# Bukti base produksi benar-benar ikut terkompilasi (bukan cuma niat di skrip).
# String ada di libapp.so sebagai data biner, jadi pakai grep -a (bukan strings).
SO="$(mktemp)"; unzip -p "$OUT/coco.apk" lib/arm64-v8a/libapp.so > "$SO"
if ! grep -aq "noco-scm.beraucoal.co.id/api" "$SO"; then
  echo "API_BASE produksi tidak ditemukan di APK — batal rilis"; rm -f "$SO"; exit 1
fi
rm -f "$SO"
echo "cek base produksi: ok"
python3 - "$VER" "$BUILD" "$MIN" "$NOTES" "https://github.com/$REPO/releases/download/v$VER/coco.apk" > "$OUT/version.json" <<'EOF'
import json, sys
v, b, m, n, url = sys.argv[1:]
print(json.dumps({'version': v, 'build': int(b), 'min_build': int(m), 'apk_url': url, 'notes': n}))
EOF
cat "$OUT/version.json"
if gh release view "v$VER" --repo "$REPO" >/dev/null 2>&1; then
  echo "rilis v$VER sudah ada → replace aset (versi tidak dinaikkan, sesuai aturan versi)"
  gh release upload "v$VER" "$OUT/coco.apk" "$OUT/version.json" --repo "$REPO" --clobber
  if [ -n "$NOTES" ]; then gh release edit "v$VER" --repo "$REPO" --title "COCO $VER" --notes "$NOTES"; fi
else
  gh release create "v$VER" "$OUT/coco.apk" "$OUT/version.json" --repo "$REPO" --title "COCO $VER" --notes "${NOTES:-COCO $VER}"
fi
curl -sL "$BASE/version.json"; echo
