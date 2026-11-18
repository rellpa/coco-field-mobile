#!/usr/bin/env bash
# Build PWA COCO (web untuk pengguna iPhone; Android tetap APK).
#
#   tool/build_web.sh            → build/web siap di-hosting (HTTPS wajib di luar localhost)
#
# Kenapa ada script ini (bukan cukup `flutter build web`):
# - Flutter 3.41 tidak lagi membuat service worker cache; flutter_service_worker.js
#   hanya meng-unregister dirinya. Tanpa SW sendiri app tidak bisa dibuka offline.
# - --no-web-resources-cdn: canvaskit dilayani dari server sendiri (bukan gstatic),
#   supaya ikut tersimpan offline dan tetap jalan di VPS lokal.
# - sw.js dibuat dengan daftar SEMUA file build + versi = hash isi, supaya
#   setiap build baru otomatis menggantikan cache lama.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/Library/Flutter/flutter/bin:$PATH"

# Penanda build: commit + waktu, ditampilkan di layar login (`appBuildStamp`).
# Tanpa ini build lama di salah satu URL sulit dibedakan dari bug nyata.
# Format sengaja memakai nama bulan (owner 2026-11-18, dua kali salah baca): format angka
# `mmddHHMM` membuat tanggal 11-18 terbaca seperti nomor versi "1118", sehingga build baru
# disangka build lama. Commit ditaruh paling depan supaya pembeda utamanya jelas.
HASH=""
if git rev-parse --short HEAD >/dev/null 2>&1; then
  HASH="$(git rev-parse --short HEAD)"
  # build yang isinya belum di-commit: tandai jelas, jangan pura-pura jadi commit itu
  if [ -n "$(git status --porcelain)" ]; then HASH="$HASH+dirty"; fi
fi
STAMP="$(date +'%d %b %H:%M')"
if [ -n "$HASH" ]; then STAMP="$HASH · $STAMP"; fi
echo "build stamp: $STAMP"

flutter build web --release --no-web-resources-cdn \
  --dart-define=COCO_BUILD="$STAMP" "$@"

python3 - <<'EOF'
import hashlib, json, os, re
root = 'build/web'
skip = {'sw.js', 'flutter_service_worker.js', '.last_build_id'}
files = sorted(
    os.path.relpath(os.path.join(d, f), root)
    for d, _, fs in os.walk(root) for f in fs
    if f not in skip and not f.endswith('.symbols') and not f.endswith('.map')
    # Build JS (bukan --wasm) memakai canvaskit; skwasm/wimp tidak dimuat → jangan precache
    # (hemat ±12 MB; kuota Safari iOS lebih ketat, install SW gagal total bila addAll gagal).
    and not re.match(r'canvaskit/(skwasm|wimp)', os.path.relpath(os.path.join(d, f), root)))
h = hashlib.sha256()
for f in files:
    h.update(f.encode()); h.update(open(os.path.join(root, f), 'rb').read())
ver = h.hexdigest()[:12]

# Matikan SW bawaan Flutter (yang hanya menghapus dirinya & bisa menghapus SW kita).
bp = os.path.join(root, 'flutter_bootstrap.js')
s = open(bp).read()
s2 = re.sub(r'serviceWorkerSettings:\s*\{[^}]*\}\s*,?', '', s)
open(bp, 'w').write(s2)
fsw = os.path.join(root, 'flutter_service_worker.js')
if os.path.exists(fsw): os.remove(fsw)

sw = open('web_sw/sw.template.js').read()
sw = sw.replace('__VERSION__', ver).replace('__FILES__', json.dumps(['./'] + files))
open(os.path.join(root, 'sw.js'), 'w').write(sw)
size = sum(os.path.getsize(os.path.join(root, f)) for f in files)
print(f'sw.js versi {ver}: {len(files)} file, {size/1e6:.1f} MB · serviceWorkerSettings dibuang: {s != s2}')
EOF
