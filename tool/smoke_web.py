#!/usr/bin/env python3
"""Gerbang smoke-test setelah deploy web COCO.

Dipakai SETELAH `tool/build_web.sh` + rsync ke ARIA, dan SEBELUM bilang "sudah live".
Menjawab tiga kegagalan yang berulang di proyek ini:

  1. build basi (SW/asset lama masih dilayani)      → cek versi SW + build stamp
  2. salah environment (web narik produksi)        → cek header X-COCO-Env
  3. "gagal login" (sebenarnya bukan login)        → uji signIn sungguhan lewat proxy
                                                     dengan akun uji sementara

Akun uji hanya dibuat di STAGING lalu dihapus. Produksi: hanya cek go/no-go tanpa akun.

Pemakaian:
    python3 tool/smoke_web.py                 # cek penuh (staging via /demo-api)
    python3 tool/smoke_web.py --no-account    # lewati bagian akun (kalau nb sesi habis)

Exit code 0 = semua lulus. Selain 0 = ada yang gagal, jangan lapor "sudah live".
"""
import argparse
import json
import secrets
import subprocess
import sys
import urllib.error
import urllib.request

WEB = 'https://coco.43-129-37-20.sslip.io'
ENV = 'noco-scm-stg'
STG = 'https://noco-scm-stg.beraucoal.co.id'

ok_all = True


def say(ok, label, extra=''):
    global ok_all
    if not ok:
        ok_all = False
    print(('PASS  ' if ok else 'FAIL  ') + label + ((' — ' + str(extra)) if extra else ''))


def http(method, url, body=None, token=None, origin=None):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, method=method)
    req.add_header('Content-Type', 'application/json')
    req.add_header('X-Authenticator', 'basic')
    if origin:
        req.add_header('Origin', origin)
    if token:
        req.add_header('Authorization', 'Bearer ' + token)
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return r.status, json.loads(r.read().decode() or '{}')
    except urllib.error.HTTPError as e:
        try:
            return e.code, json.loads(e.read().decode() or '{}')
        except Exception:
            return e.code, {}


def get(url):
    try:
        with urllib.request.urlopen(url, timeout=60) as r:
            return r.status, r.read().decode()
    except urllib.error.HTTPError as e:
        return e.code, ''


def nb(args):
    o = subprocess.run(['nb', 'api'] + args + ['--env', ENV, '-j'], capture_output=True, text=True)
    t = (o.stdout or '') + (o.stderr or '')
    i = t.find('{')
    if i < 0:
        return {}
    try:
        return json.JSONDecoder().raw_decode(t[i:])[0]
    except Exception:
        return {}


def check_shell(local_sw=None):
    c, body = get(WEB + '/')
    say(c == 200, 'index.html dilayani', c)
    c, sw = get(WEB + '/sw.js')
    say(c == 200 and 'const CACHE' in sw, 'sw.js ada & berisi CACHE', c)
    ver = ''
    for line in sw.splitlines():
        if line.startswith('const CACHE'):
            ver = line.split("'")[1] if "'" in line else line
    say(bool(ver), 'versi SW terbaca', ver)
    if local_sw:
        say(ver.endswith(local_sw), 'versi SW live == build lokal', '%s vs %s' % (ver, local_sw))
    c, js = get(WEB + '/main.dart.js')
    say(c == 200 and len(js) > 1_000_000, 'main.dart.js utuh', '%s (%d KB)' % (c, len(js) // 1024))


def check_env_switch():
    # Jalur demo harus ke staging, jalur biasa ke produksi. Header ditanam nginx.
    for path, want in (('/demo-api/app:getInfo', 'stg'), ('/api/app:getInfo', 'prod')):
        req = urllib.request.Request(WEB + path)
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                got = r.headers.get('X-COCO-Env')
                say(got == want, '%s -> env %s' % (path, want), got)
        except urllib.error.HTTPError as e:
            got = e.headers.get('X-COCO-Env')
            say(got == want, '%s -> env %s' % (path, want), '%s (%s)' % (got, e.code))


def check_login():
    """Akun uji sementara: signIn lewat proxy harus 200 dan role gate app harus lolos."""
    roles = (nb(['resource', 'list', '--resource', 'roles', '--page-size', '100']).get('data') or [])
    if not any(r.get('name') == 'plant_ff' for r in roles):
        say(False, 'role plant_ff ada di staging')
        return
    say(True, 'role plant_ff ada di staging')

    suffix = secrets.token_hex(3)
    username = 'smoke-web-' + suffix
    password = secrets.token_urlsafe(16)
    u = nb(['resource', 'create', '--resource', 'users',
            '--values', json.dumps({'username': username, 'nickname': 'smoke web',
                                    'email': username + '@uji.invalid', 'password': password})])
    uid = (u.get('data') or {}).get('id')
    if not uid:
        say(False, 'buat akun uji', json.dumps(u)[:200])
        return
    nb(['resource', 'create', '--resource', 'rolesUsers',
        '--values', json.dumps({'userId': uid, 'roleName': 'plant_ff'})])
    try:
        c, d = http('POST', WEB + '/demo-api/auth:signIn', {'account': username, 'password': password},
                    origin=WEB)
        tok = (d.get('data') or {}).get('token')
        say(c == 200 and bool(tok), 'signIn via /demo-api', c if not tok else 'token ok')
        if not tok:
            say(False, 'pesan server', json.dumps(d)[:200])
            return
        c, d = http('GET', WEB + '/demo-api/auth:check', token=tok, origin=WEB)
        dd = d.get('data') or {}
        names = [r.get('name') if isinstance(r, dict) else r for r in (dd.get('roles') or [])]
        say(c == 200 and dd.get('id') == uid, 'auth:check', c)
        # INI gate yang bikin "gagal login" padahal password benar.
        say(any(n in ('plant_ff', 'plantpemandu') for n in names),
            'role gate app (plant_ff/plantpemandu) lolos', names)
        c, d = http('GET', WEB + '/demo-api/mobile_submission:list?pageSize=1', token=tok, origin=WEB)
        say(c == 200, 'ACL baca mobile_submission', c)
    finally:
        nb(['resource', 'destroy', '--resource', 'rolesUsers',
            '--filter', json.dumps({'userId': uid, 'roleName': 'plant_ff'})])
        nb(['resource', 'destroy', '--resource', 'users', '--filter-by-tk', str(uid)])
        left = nb(['resource', 'list', '--resource', 'users',
                   '--filter', json.dumps({'username': username})]).get('data') or []
        say(not left, 'akun uji dibersihkan')


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--no-account', action='store_true', help='lewati uji signIn (tanpa tulis ke staging)')
    ap.add_argument('--sw', default=None, help='versi sw.js hasil build lokal (12 hex) untuk dibandingkan')
    a = ap.parse_args()

    print('== shell ==')
    check_shell(a.sw)
    print('== environment ==')
    check_env_switch()
    if a.no_account:
        print('== login == (dilewati)')
    else:
        print('== login ==')
        check_login()

    print()
    print('HASIL:', 'SEMUA PASS' if ok_all else 'ADA YANG GAGAL')
    return 0 if ok_all else 1


if __name__ == '__main__':
    sys.exit(main())
