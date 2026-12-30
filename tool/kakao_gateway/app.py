"""Staging CFM relay for the ITSB photo-only API."""

import hashlib
import os
import sqlite3
import time
from contextlib import closing
from pathlib import Path
from urllib.parse import urlsplit
from uuid import UUID

import httpx
from fastapi import FastAPI, File, Header, HTTPException, UploadFile
from fastapi.responses import JSONResponse

NOCO_AUTH = "https://noco-scm-stg.beraucoal.co.id/api/auth:check"
ROLES = {"plant_ff", "plantpemandu"}
MAX_BYTES = 12 * 1024 * 1024
DEFINITIVE_REJECTION = {401, 403, 413, 422, 429}


def create_app(itsb_base, api_key, database, transport=None):
    base = urlsplit(itsb_base)
    if (base.scheme != "https" or not base.hostname or base.username is not None or
            base.password is not None or base.query or base.fragment or not api_key.strip()):
        raise RuntimeError("Konfigurasi API Kakao UAT belum valid.")
    endpoint = itsb_base.rstrip("/") + "/v1/integrasi/analisis"
    with closing(sqlite3.connect(database)) as db:
        db.execute("PRAGMA journal_mode=WAL")
        db.execute("""
            CREATE TABLE IF NOT EXISTS analysis (
                officer_id INTEGER NOT NULL, request_id TEXT NOT NULL, digest TEXT NOT NULL,
                started REAL NOT NULL, upstream_id INTEGER,
                PRIMARY KEY (officer_id, request_id)
            )
        """)

    app = FastAPI(docs_url=None, redoc_url=None, openapi_url=None)

    async def officer(authorization):
        if not authorization.startswith("Bearer ") or not authorization[7:].strip():
            raise HTTPException(401, "Sesi CFM tidak tersedia. Masuk kembali.")
        try:
            async with httpx.AsyncClient(transport=transport, timeout=8) as client:
                response = await client.get(NOCO_AUTH, headers={"Authorization": authorization})
            if response.status_code in (401, 403):
                raise HTTPException(401, "Sesi CFM sudah berakhir. Masuk kembali.")
            if response.status_code != 200:
                raise ValueError
            user = response.json().get("data")
            if not isinstance(user, dict) or type(user.get("id")) is not int:
                raise HTTPException(401, "Sesi CFM tidak valid. Masuk kembali.")
            roles = user.get("roles")
            if not isinstance(roles, list) or not any(
                isinstance(role, dict) and isinstance(role.get("name"), str) and role["name"] in ROLES
                for role in roles
            ):
                raise HTTPException(403, "Akun ini tidak memiliki akses Analisis Kakao.")
            return user["id"]
        except (httpx.HTTPError, TypeError, ValueError, AttributeError) as exc:
            raise HTTPException(503, "Sesi CFM belum dapat diperiksa. Coba lagi.") from exc

    def find(actor, request_id):
        with closing(sqlite3.connect(database)) as db:
            db.row_factory = sqlite3.Row
            return db.execute(
                "SELECT digest, started, upstream_id FROM analysis WHERE officer_id=? AND request_id=?",
                (actor, request_id),
            ).fetchone()

    async def itsb(method, path, **kwargs):
        async with httpx.AsyncClient(transport=transport, timeout=24) as client:
            return await client.request(
                method, endpoint + path, headers={"X-API-Key": api_key, "Accept": "application/json"}, **kwargs
            )

    def analysis_response(response, request_id):
        try:
            data = response.json()
            if not isinstance(data, dict) or response.status_code not in (200, 202) or data.get("status") not in (
                "selesai", "antre", "diproses", "gagal", "menunggu_model"
            ):
                raise ValueError
        except ValueError as exc:
            raise HTTPException(502, "Layanan analisis belum memberikan hasil yang dapat dibaca.") from exc
        result = {k: data[k] for k in (
            "status", "model_versi", "kesimpulan", "deteksi",
        ) if k in data}
        result["id"] = request_id
        return JSONResponse(result, status_code=response.status_code, headers={"Cache-Control": "no-store"})

    async def result_for(record, request_id):
        if record["upstream_id"] is None:
            if time.time() - record["started"] < 30:
                return JSONResponse(
                    {"id": request_id, "status": "antre"}, status_code=202, headers={"Cache-Control": "no-store"}
                )
            raise HTTPException(409, "Penerimaan foto belum terkonfirmasi. Hubungi pengelola sebelum mengirim ulang.")
        try:
            response = await itsb("GET", f'/{record["upstream_id"]}')
            if response.status_code == 404:
                raise HTTPException(404, "Hasil analisis tidak lagi tersedia.")
            result = analysis_response(response, request_id)
            payload = response.json()
            if (type(payload.get("id")) is not int
                    or payload["id"] != record["upstream_id"]
                    or payload.get("referensi") != request_id):
                raise HTTPException(502, "Identitas hasil analisis tidak sesuai. Periksa kembali.")
            return result
        except httpx.HTTPError as exc:
            raise HTTPException(503, "Hasil belum dapat diambil. Coba Periksa hasil.") from exc

    @app.post("/v1/cfm/kakao/{attempt}")
    async def submit(attempt: UUID, file: UploadFile = File(...), authorization: str = Header(default="")):
        actor = await officer(authorization)
        request_id = str(attempt)
        photo = await file.read(MAX_BYTES + 1)
        if len(photo) > MAX_BYTES:
            raise HTTPException(413, "Foto melebihi 12 MB. Pilih foto lebih kecil.")
        if photo.startswith(b"\x89PNG\r\n\x1a\n"):
            filename, mime = "buah.png", "image/png"
        elif photo.startswith(b"\xff\xd8\xff"):
            filename, mime = "buah.jpg", "image/jpeg"
        else:
            raise HTTPException(422, "Gunakan foto JPEG atau PNG.")
        digest = hashlib.sha256(photo).hexdigest()
        with closing(sqlite3.connect(database)) as db, db:
            created = db.execute(
                "INSERT OR IGNORE INTO analysis (officer_id, request_id, digest, started) VALUES (?, ?, ?, ?)",
                (actor, request_id, digest, time.time()),
            ).rowcount
        if not created:
            existing = find(actor, request_id)
            if existing["digest"] != digest:
                raise HTTPException(409, "Foto berbeda untuk permintaan yang sama.")
            return await result_for(existing, request_id)

        try:
            response = await itsb(
                "POST", "", files={"file": (filename, photo, mime)},
                data={"organ": "buah", "referensi": request_id, "tunggu_detik": "10"},
            )
        except httpx.HTTPError as exc:
            raise HTTPException(503, "Penerimaan foto belum pasti. Ketuk Periksa hasil.") from exc

        if response.status_code in DEFINITIVE_REJECTION:
            with closing(sqlite3.connect(database)) as db, db:
                db.execute("DELETE FROM analysis WHERE officer_id=? AND request_id=?", (actor, request_id))
            if response.status_code == 429:
                raise HTTPException(429, "Batas analisis sementara tercapai. Coba lagi nanti.")
            if response.status_code in (413, 422):
                raise HTTPException(response.status_code, "Foto ditolak layanan analisis. Pilih foto lain.")
            raise HTTPException(502, "Akses layanan analisis perlu diperiksa pengelola.")

        result = analysis_response(response, request_id)
        try:
            upstream = response.json()
            upstream_id = upstream["id"]
            if type(upstream_id) is not int or upstream_id <= 0 or upstream.get("referensi") != request_id:
                raise ValueError
        except (KeyError, ValueError) as exc:
            raise HTTPException(502, "Layanan analisis tidak mengembalikan referensi yang sesuai.") from exc
        with closing(sqlite3.connect(database)) as db, db:
            db.execute(
                "UPDATE analysis SET upstream_id=? WHERE officer_id=? AND request_id=?",
                (upstream_id, actor, request_id),
            )
        return result

    @app.get("/v1/cfm/kakao/{attempt}")
    async def read(attempt: UUID, authorization: str = Header(default="")):
        actor = await officer(authorization)
        request_id = str(attempt)
        record = find(actor, request_id)
        if record is None:
            raise HTTPException(404, "Pengiriman foto belum tercatat.")
        return await result_for(record, request_id)

    return app


def from_env():
    """Run with uvicorn app:from_env --factory behind the staging HTTPS proxy."""
    database = Path(os.environ["CFM_KAKAO_DB"])
    database.parent.mkdir(parents=True, exist_ok=True)
    return create_app(os.environ["CFM_KAKAO_ITSB_BASE"], os.environ["CFM_KAKAO_ITSB_KEY"], database)
