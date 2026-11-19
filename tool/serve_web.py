#!/usr/bin/env python3
"""Server lokal untuk uji PWA: layani build/web + teruskan /api/* ke NocoBase.

  python3 tool/serve_web.py [port] [upstream] [root]
  default: 8770, https://noco-scm-stg.beraucoal.co.id, build/web

Path /demo-api/* diteruskan ke <upstream>/api/* (staging) — dipakai mode demo
(kode DEMO) supaya dua "server" bisa dicoba dari satu origin tanpa CORS.
Kalau env COCO_PROD_UP diisi, /api/* diteruskan ke sana (produksi); kalau kosong
/api/* ikut <upstream> seperti dulu (enak buat dev lokal).

Kenapa proxy: NocoBase menolak sign-in dari origin lain ("Invalid sign-in origin"),
dan browser selalu mengirim header Origin. Proxy mengganti Origin/Referer dengan
origin NocoBase sendiri. Di VPS nanti padanannya nginx:
  location /api/ { proxy_pass https://<nocobase>/api/; proxy_set_header Origin https://<nocobase>; ... }
Hanya untuk uji lokal (http://localhost dianggap aman oleh browser untuk SW/GPS).
"""
import http.server, os, sys, urllib.request, urllib.error

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8770
UP = (sys.argv[2] if len(sys.argv) > 2 else 'https://noco-scm-stg.beraucoal.co.id').rstrip('/')
ROOT = os.path.abspath(sys.argv[3]) if len(sys.argv) > 3 else os.path.join(os.path.dirname(__file__), '..', 'build', 'web')
# Produksi: kalau diisi, /api/* ke sini; /demo-api/* tetap ke UP (staging).
PROD = (os.environ.get('COCO_PROD_UP') or '').rstrip('/')
HOP = {'host', 'origin', 'referer', 'connection', 'accept-encoding', 'content-length', 'transfer-encoding'}

class H(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *a, **k): super().__init__(*a, directory=ROOT, **k)

    def _proxy(self):
        # Uji "tanpa sinyal": kalau env COCO_OFFLINE_FILE diisi dan berkasnya ada,
        # semua permintaan API ditolak 503 (server uji TIDAK dihubungi). Hanya untuk
        # uji lokal — default (env kosong) tidak mengubah apa pun.
        off = os.environ.get('COCO_OFFLINE_FILE', '')
        if off and os.path.exists(off):
            data = b'{"errors":[{"message":"Uji offline lokal: server tidak dihubungi"}]}'
            self.send_response(503)
            self.send_header('Content-Type', 'application/json')
            self.send_header('Content-Length', str(len(data)))
            self.end_headers()
            self.wfile.write(data)
            return
        body = self.rfile.read(int(self.headers.get('Content-Length') or 0)) or None
        path = self.path
        if path.startswith('/demo-api/'):
            up = UP
            path = '/api/' + path[len('/demo-api/'):]
        else:
            up = PROD or UP
        req = urllib.request.Request(up + path, data=body, method=self.command)
        for k, v in self.headers.items():
            if k.lower() not in HOP: req.add_header(k, v)
        req.add_header('Origin', up); req.add_header('Referer', up + '/')
        try:
            r = urllib.request.urlopen(req, timeout=60); code, hdrs, data = r.status, r.headers, r.read()
        except urllib.error.HTTPError as e:
            code, hdrs, data = e.code, e.headers, e.read()
        except Exception as e:
            self.send_error(502, str(e)); return
        self.send_response(code)
        for k, v in hdrs.items():
            if k.lower() not in HOP and not k.lower().startswith('access-control'): self.send_header(k, v)
        self.send_header('Content-Length', str(len(data))); self.end_headers(); self.wfile.write(data)

    def _api(self):
        return self.path.startswith('/api/') or self.path.startswith('/demo-api/')

    def do_GET(self):
        if self._api(): return self._proxy()
        return super().do_GET()
    def do_POST(self):
        if self._api(): return self._proxy()
        self.send_error(405)
    do_PUT = do_PATCH = do_DELETE = do_POST

    def end_headers(self):
        if not (self.path.startswith('/api/') or self.path.startswith('/demo-api/')):
            # Semua berkas app selalu dicek ulang: nama aset tidak ber-hash (main.dart.js,
            # MaterialIcons-Regular.otf), jadi tanpa ini browser bisa menyajikan berkas lama
            # dan perubahan (mis. ikon baru) tidak kelihatan walau build sudah diperbarui.
            self.send_header('Cache-Control', 'no-cache')
        super().end_headers()

print(f'PWA: http://localhost:{PORT}/  ·  /api → {PROD or UP}  ·  /demo-api → {UP}/api  ·  root {ROOT}')
http.server.ThreadingHTTPServer(('0.0.0.0', PORT), H).serve_forever()
