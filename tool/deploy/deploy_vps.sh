#!/usr/bin/env bash
# Deploy COCO web ke VPS. Butuh SSH key terdaftar; tidak memakai password.
#   tool/deploy/deploy_vps.sh            → upload build/web + backup web lama + muat ulang nginx
#
# PENTING (insiden 20 Nov 2026): skrip ini **tidak lagi menyentuh** /etc/nginx/sites-available/coco.
# Dulu ia menyalin template conf dari repo; template itu sempat tertinggal (versi lama: `/api` ke STAGING,
# tanpa `/demo-api`) dan menimpa conf live → login demo mati + login produksi nyasar ke staging.
# Conf nginx dipasang hanya lewat tool/deploy/deploy_nginx_conf.sh (sengaja dijalankan).
# Situs lain di nginx VPS tidak diubah: hanya /var/www/coco.
set -euo pipefail
cd "$(dirname "$0")/../.."
HOST=${HOST:-ubuntu@43.129.37.20}
KEY=${KEY:-$HOME/.ssh/id_ed25519_vps}
SSH="ssh -i $KEY -o BatchMode=yes"
[ -f build/web/sw.js ] || { echo "build/web belum ada: jalankan tool/build_web.sh"; exit 1; }
STAMP=$(date +%Y%m%d_%H%M); echo "backup web lama di VPS: /tmp/coco_web_backup_$STAMP.tgz"
$SSH "$HOST" "sudo tar -C /var/www/coco -czf /tmp/coco_web_backup_$STAMP.tgz . 2>/dev/null || true"
tar -C build/web -czf - . | $SSH "$HOST" 'rm -rf /tmp/coco_new && mkdir -p /tmp/coco_new && tar -C /tmp/coco_new -xzf -'
$SSH "$HOST" 'set -e
  sudo mkdir -p /var/www/coco
  sudo rsync -a --delete /tmp/coco_new/ /var/www/coco/
  sudo chown -R www-data:www-data /var/www/coco
  echo "deploy ok: $(grep -o "coco-shell-[a-f0-9]*" /var/www/coco/sw.js || true)"'
echo "catatan: conf nginx tidak disentuh. Pasang template repo: bash tool/deploy/deploy_nginx_conf.sh"
