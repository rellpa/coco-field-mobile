import asyncio
from uuid import uuid4

import httpx

from app import create_app


PHOTO = b"\x89PNG\r\n\x1a\nfixture"


def test_gateway_authorization_and_idempotency(tmp_path):
    async def scenario():
        posts = 0
        started = asyncio.Event()
        release = asyncio.Event()
        reference = None
        response_fields = {}

        async def upstream(request):
            nonlocal posts, reference
            if request.url.host == "noco-scm-stg.beraucoal.co.id":
                assert "x-api-key" not in request.headers
                token = request.headers["authorization"]
                if token == "Bearer expired":
                    return httpx.Response(401)
                name = "plant_ff" if token != "Bearer outsider" else "other"
                return httpx.Response(200, json={"data": {"id": 9 if token == "Bearer second" else 5,
                                                          "roles": [{"name": name}]}})
            assert request.headers["x-api-key"] == "fixture-key"
            assert "authorization" not in request.headers
            if request.method == "POST":
                posts += 1
                body = await request.aread()
                assert PHOTO in body and b'name="organ"' in body and b"kebun_id" not in body
                assert reference.encode() in body
                started.set()
                await release.wait()
                return httpx.Response(202, json={"id": 31, "status": "diproses", "referensi": reference})
            assert request.url.path.endswith("/31")
            return httpx.Response(200, json={"id": 31, "status": "selesai", "deteksi": [
                {"nama": "Fixture", "kotak": {"x": .1, "y": .2, "w": .3, "h": .4}}
            ], "referensi": reference, **response_fields})

        app = create_app("https://kakao.example", "fixture-key", tmp_path / "requests.db",
                         transport=httpx.MockTransport(upstream))
        async with httpx.AsyncClient(transport=httpx.ASGITransport(app), base_url="http://test") as client:
            reference = str(uuid4())
            route = f"/v1/cfm/kakao/{reference}"
            headers = {"Authorization": "Bearer first"}
            files = {"file": ("buah.png", PHOTO, "image/png")}
            assert (await client.get(route)).status_code == 401
            assert (await client.get(route, headers={"Authorization": "Bearer expired"})).status_code == 401
            assert (await client.get(route, headers={"Authorization": "Bearer outsider"})).status_code == 403
            task = asyncio.create_task(client.post(route, files=files, headers=headers))
            await asyncio.wait_for(started.wait(), timeout=5)
            duplicate = await client.post(route, files=files, headers=headers)
            assert duplicate.status_code == 202
            assert duplicate.json()["status"] == "antre"
            changed = await client.post(route, files={"file": ("b.png", PHOTO + b"x")}, headers=headers)
            assert changed.status_code == 409
            release.set()
            assert (await task).status_code == 202
            assert (await client.get(route, headers={"Authorization": "Bearer second"})).status_code == 404
            result = await client.get(route, headers=headers)
            assert result.status_code == 200 and result.json()["id"] == reference
            assert result.json()["deteksi"][0]["kotak"]["x"] == .1
            assert (await client.post(route, files=files, headers=headers)).status_code == 200
            for override in ({"id": 32}, {"referensi": str(uuid4())}, {"referensi": None}):
                response_fields = override
                mismatch = await client.get(route, headers=headers)
                assert mismatch.status_code == 502
                assert "deteksi" not in mismatch.json()
            assert posts == 1

    asyncio.run(scenario())
