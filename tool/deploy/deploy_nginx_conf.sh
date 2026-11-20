#!/usr/bin/env bash
# Pasang conf nginx COCO ke VPS — sengaja dijalankan, TIDAK dipakai deploy web rutin.
#   tool/deploy/deploy_nginx_conf.sh
#
# Kenapa terpisah (insiden 20 Nov 2026): deploy_vps.sh dulu menyalin template conf dari repo; template
# itu sempat tertinggal (versi lama: `/api` ke STAGING, tanpa `/demo-api`) dan menimpa conf live →
# login Demo mati + login Produksi nyasar ke staging.
#
# Conf yang benar: `/api/` → NocoBase PRODUKSI, `/demo-api/` → NocoBase STAGING, pakai resolver
# (insiden 8 Nov 2026: hostname literal di proxy_pass meng-cache IP dan bikin login timeout).
# Skrip membandingkan dulu; kalau conf live sudah sama, tidak menulis apa pun. Setelah reload,
# kedua jalur diuji: harus balas JSON, bukan halaman SPA.
set -euo pipefail
cd "$(dirname "$0")/../.."
HOST=${HOST:-ubuntu@43.129.37.20}
SITE=${SITE:-https://coco.43-129-37-20.sslip.io}
KEY=${KEY:-$HOME/.ssh/id_ed25519_vps}
SSH="ssh -i $KEY -o BatchMode=yes"
LOKAL=tool/deploy/nginx_coco.conf

[ -f "$LOKAL" ] || { echo "template $LOKAL tidak ada"; exit 1; }
grep -q 'set \$nb_prod' "$LOKAL" || { echo "TOLAK: $LOKAL tidak memuat \$nb_prod — bukan conf coco yang benar"; exit 1; }
grep -q 'location /demo-api/' "$LOKAL" || { echo "TOLAK: $LOKAL tidak memuat /demo-api — login Demo akan mati"; exit 1; }

$SSH "$HOST" 'sudo cat /etc/nginx/sites-available/coco' > /tmp/coco_conf_now.txt 2>/dev/null || true
if diff -q "$LOKAL" /tmp/coco_conf_now.txt >/dev/null 2>&1; then
  echo "conf live sudah sama dengan template: tidak ada yang dipasang"
else
  echo "--- beda template vs conf live (maks 20 baris):"; diff "$LOKAL" /tmp/coco_conf_now.txt | head -20 || true
  $SSH "$HOST" 'cat > /tmp/nginx_coco.conf' < "$LOKAL"
  $SSH "$HOST" 'set -e
    sudo cp /etc/nginx/sites-available/coco /tmp/nginx_coco.prev
    sudo cp /tmp/nginx_coco.conf /etc/nginx/sites-available/coco
    sudo ln -sf /etc/nginx/sites-available/coco /etc/nginx/sites-enabled/coco
    if ! sudo nginx -t; then echo "nginx -t gagal: conf dikembalikan"; sudo cp /tmp/nginx_coco.prev /etc/nginx/sites-available/coco; exit 1; fi
    sudo systemctl reload nginx
    echo "conf dipasang + nginx reload"'
fi

# Bukti hidup: kedua jalur harus JSON (kalau jatuh ke SPA, balasannya text/html).
for p in api demo-api; do
  ct=$(curl -s -o /dev/null -w '%{content_type}' "$SITE/$p/app:getInfo")
  code=$(curl -s -o /dev/null -w '%{http_code}' "$SITE/$p/app:getInfo")
  case "$ct" in
    application/json*) echo "  /$p  ok  ($code, $ct)";;
    *) echo "  /$p  GAGAL ($code, $ct) — proxy tidak jalan, cek conf"; exit 1;;
  esac
done
echo "selesai: /api → produksi, /demo-api → staging"
