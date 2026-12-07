import base64
import io
import shutil
from pathlib import Path

import pytest
from mutagen.flac import FLAC, Picture
from mutagen.id3 import APIC, ID3
from mutagen.mp4 import MP4, MP4Cover
from mutagen.oggopus import OggOpus
from PIL import Image

from tests.test_files import upload
from tests.test_shares import anon

DATA = Path(__file__).parent / "data"


def picture(size=(1200, 800), color="red", fmt="JPEG", mode="RGB") -> bytes:
    out = io.BytesIO()
    Image.new(mode, size, color).save(out, fmt)
    return out.getvalue()


def with_cover(tmp_path, ext: str, cover: bytes | None, kind: int = 3) -> bytes:
    """A tiny silent audio file of type `ext`, with `cover` embedded."""
    path = tmp_path / f"song.{ext}"
    shutil.copy(DATA / f"silence.{ext}", path)
    if cover is not None:
        if ext == "mp3":
            tags = ID3()
            tags.add(APIC(encoding=3, mime="image/jpeg", type=kind, desc="", data=cover))
            tags.save(path)
        elif ext == "m4a":
            audio = MP4(path)
            audio["covr"] = [MP4Cover(cover, imageformat=MP4Cover.FORMAT_JPEG)]
            audio.save()
        else:
            pic = Picture()
            pic.type, pic.mime, pic.data = kind, "image/jpeg", cover
            if ext == "flac":
                audio = FLAC(path)
                audio.add_picture(pic)
            else:
                audio = OggOpus(path)
                audio["metadata_block_picture"] = [base64.b64encode(pic.write()).decode()]
            audio.save()
    return path.read_bytes()


def as_image(data: bytes) -> Image.Image:
    image = Image.open(io.BytesIO(data))
    image.load()
    return image


@pytest.mark.parametrize("ext", ["mp3", "m4a", "flac", "opus"])
def test_cover_is_read_and_shrunk(client, user, tmp_path, ext):
    node = upload(client, user["root_id"], f"song.{ext}", with_cover(tmp_path, ext, picture()))
    assert node["kind"] == "audio"
    r = client.get(f"/api/files/{node['id']}/cover")
    assert r.status_code == 200, r.text
    assert r.headers["content-type"] == "image/jpeg"
    assert "immutable" in r.headers["cache-control"]
    image = as_image(r.content)
    assert image.format == "JPEG" and image.size == (512, 341)
    assert image.getpixel((10, 10))[0] > 200  # still red


def test_no_cover(client, user, tmp_path):
    node = upload(client, user["root_id"], "plain.mp3", with_cover(tmp_path, "mp3", None))
    assert client.get(f"/api/files/{node['id']}/cover").status_code == 404
    assert client.get(f"/api/files/{node['id']}/cover").status_code == 404  # (from the cache)


def test_not_audio_or_broken(client, user, tmp_path):
    root = user["root_id"]
    text = upload(client, root, "notes.txt", b"hello")
    assert client.get(f"/api/files/{text['id']}/cover").status_code == 404
    junk = upload(client, root, "junk.mp3", b"not really audio")
    assert client.get(f"/api/files/{junk['id']}/cover").status_code == 404
    bad_picture = upload(client, root, "bad.mp3", with_cover(tmp_path, "mp3", b"not an image"))
    assert client.get(f"/api/files/{bad_picture['id']}/cover").status_code == 404
    assert client.get(f"/api/files/{root}/cover").status_code == 404  # a folder


def test_front_cover_preferred_and_transparency(client, user, tmp_path):
    path = tmp_path / "two.mp3"
    shutil.copy(DATA / "silence.mp3", path)
    tags = ID3()
    tags.add(APIC(encoding=3, mime="image/jpeg", type=0, desc="other", data=picture(color="blue")))
    tags.add(APIC(encoding=3, mime="image/png", type=3, desc="front", data=picture((64, 64), (0, 0, 0, 0), "PNG", "RGBA")))
    tags.save(path)
    node = upload(client, user["root_id"], "two.mp3", path.read_bytes())
    image = as_image(client.get(f"/api/files/{node['id']}/cover").content)
    assert image.size == (64, 64)  # small pictures aren't enlarged
    assert image.getpixel((5, 5)) == (255, 255, 255)  # the front cover; transparent → white


def test_cover_is_cached_and_deleted_with_the_file(client, user, tmp_path, settings):
    node = upload(client, user["root_id"], "song.mp3", with_cover(tmp_path, "mp3", picture()))
    first = client.get(f"/api/files/{node['id']}/cover").content
    cached = list((settings.storage_path / "covers").rglob("*.jpg"))
    assert len(cached) == 1 and cached[0].read_bytes() == first
    assert client.get(f"/api/files/{node['id']}/cover").content == first

    client.post("/api/nodes/delete", json={"ids": [node["id"]]})
    assert not cached[0].exists()
    assert client.get(f"/api/files/{node['id']}/cover").status_code == 404


def test_covers_are_private(client, user, tmp_path, settings):
    node = upload(client, user["root_id"], "song.mp3", with_cover(tmp_path, "mp3", picture()))
    assert anon(settings).get(f"/api/files/{node['id']}/cover").status_code == 401


def test_cover_through_a_share(client, user, tmp_path, settings):
    folder = client.post("/api/folders", json={"parent_id": user["root_id"], "name": "Music"}).json()
    inside = upload(client, folder["id"], "song.mp3", with_cover(tmp_path, "mp3", picture()))
    outside = upload(client, user["root_id"], "private.mp3", with_cover(tmp_path, "mp3", picture()))
    token = client.put(f"/api/shares/{folder['id']}", json={"mode": "read"}).json()["token"]
    visitor = anon(settings)
    assert visitor.get(f"/api/s/{token}/files/{inside['id']}/cover").status_code == 200
    assert visitor.get(f"/api/s/{token}/files/{outside['id']}/cover").status_code == 404
