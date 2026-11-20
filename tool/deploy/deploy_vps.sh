#!/usr/bin/env bash
# Deploy COCO web ke VPS (staging API). Butuh SSH key terdaftar; tidak memakai password.
#   tool/deploy/deploy_vps.sh            → upload build/web + pasang config nginx (sekali) + reload
# Situs lain di nginx VPS tidak diubah: hanya file sites-available/coco + /var/www/coco.
set -euo pipefail
cd "$(dirname "$0")/../.."
HOST=${HOST:-ubuntu@43.129.37.20}
KEY=${KEY:-$HOME/.ssh/id_ed25519_vps}
SSH="ssh -i $KEY -o BatchMode=yes"
[ -f build/web/sw.js ] || { echo "build/web belum ada: jalankan tool/build_web.sh"; exit 1; }
tar -C build/web -czf - . | $SSH "$HOST" 'rm -rf /tmp/coco_new && mkdir -p /tmp/coco_new && tar -C /tmp/coco_new -xzf -'
$SSH "$HOST" 'cat > /tmp/nginx_coco.conf' < tool/deploy/nginx_coco.conf
$SSH "$HOST" 'set -e
  sudo mkdir -p /var/www/coco
  sudo rsync -a --delete /tmp/coco_new/ /var/www/coco/
  sudo chown -R www-data:www-data /var/www/coco
  [ -f /etc/nginx/sites-available/coco ] && sudo cp /etc/nginx/sites-available/coco /tmp/nginx_coco.prev
  # Insiden 20 Nov 2026: template conf di repo sempat tertinggal (versi lama: /api ke STAGING,
  # tanpa /demo-api) dan menimpa conf live → login demo mati + login produksi nyasar ke staging.
  # Sekarang conf live DIPERTAHANKAN kecuali sengaja: FORCE_CONF=1.
  if [ -f /etc/nginx/sites-available/coco ] && [ "'"${FORCE_CONF:-0}"'" != "1" ]; then
    echo "conf nginx live dipertahankan (template repo tidak dipasang; set FORCE_CONF=1 untuk menimpa)"
  else
    sudo cp /tmp/nginx_coco.conf /etc/nginx/sites-available/coco
  fi
  sudo ln -sf /etc/nginx/sites-available/coco /etc/nginx/sites-enabled/coco
  if ! sudo nginx -t; then
    echo "nginx -t gagal: config coco dikembalikan"
    if [ -f /tmp/nginx_coco.prev ]; then sudo cp /tmp/nginx_coco.prev /etc/nginx/sites-available/coco
    else sudo rm -f /etc/nginx/sites-enabled/coco /etc/nginx/sites-available/coco; fi
    exit 1
  fi
  sudo systemctl reload nginx
  echo "deploy ok: $(grep -o "coco-shell-[a-f0-9]*" /var/www/coco/sw.js || true)"'
