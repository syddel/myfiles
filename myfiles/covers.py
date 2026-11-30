"""Cover art embedded in audio files (album art, podcast artwork).

The picture is read from the file's tags with mutagen, shrunk with Pillow and
cached on disk as a JPEG, next to the files: a file's content never changes
once uploaded (a new upload is a new file), so each cover is made only once.
"""

import base64
import io
import logging
import os
import uuid
from pathlib import Path

import mutagen
from mutagen.flac import Picture
from mutagen.id3 import ID3
from mutagen.mp4 import MP4Cover
from PIL import Image

log = logging.getLogger(__name__)

# Largest side of the cover sent to the apps: enough for a phone's full player,
# the lock screen and a car stereo, at a fraction of a typical embedded cover.
COVER_SIZE = 512

# Embedded pictures larger than this aren't decoded (a real cover is far smaller).
MAX_PICTURE_BYTES = 20 * 1024 * 1024
MAX_PIXELS = 50_000_000

FRONT_COVER = 3  # ID3 / FLAC picture type


def _best(pictures: list[tuple[int, bytes]]) -> bytes | None:
    """The front cover if there is one, otherwise the first picture."""
    pictures = [(kind, data) for kind, data in pictures if data]
    if not pictures:
        return None
    for kind, data in pictures:
        if kind == FRONT_COVER:
            return data
    return pictures[0][1]


def embedded_picture(path: Path) -> bytes | None:
    """The raw picture embedded in an audio file, or None (also for unreadable files)."""
    try:
        audio = mutagen.File(path)
    except Exception:  # mutagen raises many kinds of errors for odd files
        return None
    if audio is None:
        return None
    tags = audio.tags
    pictures: list[tuple[int, bytes]] = []
    try:
        if isinstance(tags, ID3):  # MP3, also AIFF / WAV with ID3 tags
            pictures = [(frame.type, frame.data) for frame in tags.getall("APIC")]
        elif hasattr(audio, "pictures") and audio.pictures:  # FLAC
            pictures = [(p.type, p.data) for p in audio.pictures]
        elif tags is not None and "covr" in tags:  # MP4 / M4A / M4B
            pictures = [(FRONT_COVER, bytes(c)) for c in tags["covr"] if isinstance(c, MP4Cover)]
        elif tags is not None and "metadata_block_picture" in tags:  # Ogg Vorbis / Opus
            for value in tags["metadata_block_picture"]:
                try:
                    p = Picture(base64.b64decode(value))
                except Exception:
                    continue
                pictures.append((p.type, p.data))
    except Exception:
        return None
    return _best(pictures)


def shrink(picture: bytes) -> bytes | None:
    """The picture as a JPEG no larger than COVER_SIZE, or None if it isn't a readable image."""
    if len(picture) > MAX_PICTURE_BYTES:
        return None
    try:
        with Image.open(io.BytesIO(picture)) as image:
            if image.width * image.height > MAX_PIXELS:
                return None
            image.draft("RGB", (COVER_SIZE, COVER_SIZE))  # fast JPEG decoding at a reduced size
            image.thumbnail((COVER_SIZE, COVER_SIZE))
            if image.mode != "RGB":
                # Transparent pictures go on white rather than black.
                rgba = image.convert("RGBA")
                image = Image.new("RGB", rgba.size, "white")
                image.paste(rgba, mask=rgba.getchannel("A"))
            out = io.BytesIO()
            image.save(out, "JPEG", quality=85, optimize=True)
            return out.getvalue()
    except Exception:  # not an image, truncated, unsupported format, ...
        return None


class CoverCache:
    """Covers kept on disk, one JPEG per file (an empty file: the file has none)."""

    def __init__(self, root: Path):
        self.root = root

    def path_for(self, user_id: int, key: str) -> Path:
        return self.root / str(user_id) / key[:2] / f"{key}.jpg"

    def get(self, user_id: int, key: str, source: Path) -> bytes | None:
        """The cover of the file stored at `source`, made (and kept) if need be."""
        cached = self.path_for(user_id, key)
        try:
            data = cached.read_bytes()
            return data or None
        except FileNotFoundError:
            pass
        picture = embedded_picture(source)
        data = shrink(picture) if picture else None
        try:
            cached.parent.mkdir(parents=True, exist_ok=True)
            tmp = cached.with_name(f".{uuid.uuid4().hex}.tmp")
            tmp.write_bytes(data or b"")
            os.replace(tmp, cached)
        except OSError as exc:  # can't cache: still answer
            log.warning("Couldn't cache the cover of %s: %s", source, exc)
        return data

    def delete(self, user_id: int, key: str) -> None:
        self.path_for(user_id, key).unlink(missing_ok=True)
