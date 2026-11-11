#!/bin/bash
# Buat release key COCO SEKALI SAJA. Jalankan sendiri di Terminal (password diketik owner, tidak lewat agent):
#   bash tool/make_release_key.sh            (password diketik)
#   COCO_KEY_AUTOGEN=1 bash tool/make_release_key.sh   (password acak -> ~/coco-release-key/password.txt)
# Hasil: ~/coco-release-key/coco-release.jks + android/key.properties (keduanya TIDAK di-commit, sudah di .gitignore).
# BACKUP folder ~/coco-release-key + password-nya ke tempat aman. Key hilang = user harus uninstall untuk update.
set -euo pipefail
cd "$(dirname "$0")/.."
KT="/Applications/Android Studio.app/Contents/jbr/Contents/Home/bin/keytool"
DIR="$HOME/coco-release-key"; JKS="$DIR/coco-release.jks"; ALIAS=coco
[ -f "$JKS" ] && { echo "Key sudah ada: $JKS (tidak dibuat ulang)"; exit 1; }
mkdir -p "$DIR"; chmod 700 "$DIR"
if [ "${COCO_KEY_AUTOGEN:-}" = "1" ]; then
  # Password acak 32 karakter, tidak dicetak; disimpan di $DIR/password.txt (600) untuk backup.
  P1=$(python3 -c "import secrets;print(secrets.token_urlsafe(24))")
  (umask 077; printf '%s\n' "$P1" > "$DIR/password.txt")
else
  read -rsp "Password key baru (min 6 karakter): " P1; echo
  read -rsp "Ulangi password: " P2; echo
  [ "$P1" = "$P2" ] && [ ${#P1} -ge 6 ] || { echo "Password tidak sama / terlalu pendek"; exit 1; }
fi
"$KT" -genkeypair -v -keystore "$JKS" -alias "$ALIAS" -keyalg RSA -keysize 4096 -validity 10000 \
  -storepass "$P1" -keypass "$P1" -dname "CN=COCO, O=Digitalisasi Kakao, C=ID"
umask 077
printf 'storeFile=%s\nstorePassword=%s\nkeyAlias=%s\nkeyPassword=%s\n' "$JKS" "$P1" "$ALIAS" "$P1" > android/key.properties
"$KT" -list -v -keystore "$JKS" -storepass "$P1" | grep -E "SHA256:|Alias" || true
echo "OK. Backup sekarang: $DIR (+ password). android/key.properties dibuat."
