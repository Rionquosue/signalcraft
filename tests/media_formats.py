"""Additional deterministic media inputs for the real container suite."""
import json
from pathlib import Path
import struct
import subprocess
import zlib

FIXTURES = Path(__file__).with_name("fixtures")


def tagged_png(data, profile):
    assert data[:8] == b"\x89PNG\r\n\x1a\n" and data[12:16] == b"IHDR"
    chunk = b"iCCP" + profile.encode() + b"\0\0" + zlib.compress((FIXTURES / profile).read_bytes())
    return data[:33] + struct.pack(">I", len(chunk) - 4) + chunk + struct.pack(">I", zlib.crc32(chunk)) + data[33:]


def probe(path):
    return json.loads(subprocess.check_output(
        ["ffprobe", "-v", "error", "-show_format", "-show_streams", "-of", "json", str(path)],
        timeout=10))


def additional_fixtures(ffmpeg, directory):
    fixtures = {}
    for name in ("cmyk-640x640.jpg", "progressive-1920x1080.jpg", "grayscale-640x480.jpg"):
        fixtures[name] = ("image/jpeg", (FIXTURES / name).read_bytes())

    for name, profile, pix_fmt in (
        ("srgb.png", "sRGB-v4.icc", "rgb24"),
        ("display-p3.png", "DisplayP3-v4.icc", "rgba64be"),
        ("adobe-rgb.png", "AdobeCompat-v4.icc", "rgb48be"),
    ):
        pattern = "testsrc=size=640x480"
        if pix_fmt == "rgba64be":
            pattern = "color=red@0.5:size=640x480,format=rgba"
        raw = ffmpeg(name, pattern, ["-frames:v", "1", "-pix_fmt", pix_fmt])
        assert probe(directory / name)["streams"][0]["pix_fmt"] == pix_fmt
        fixtures[name] = ("image/png", tagged_png(raw, profile))

    videos = (
        ("hdr10.mp4", "video/mp4", "hevc",
         ["-c:v", "libx265", "-x265-params", "pools=none:frame-threads=1:log-level=error:colorprim=bt2020:transfer=smpte2084:colormatrix=bt2020nc",
          "-pix_fmt", "yuv420p10le", "-color_primaries", "bt2020",
          "-color_trc", "smpte2084", "-colorspace", "bt2020nc", "-movflags", "+write_colr"],
         {"pix_fmt": "yuv420p10le", "color_primaries": "bt2020", "color_transfer": "smpte2084"}),
        ("av1.mkv", "video/x-matroska", "av1",
         ["-c:v", "libaom-av1", "-cpu-used", "8", "-color_primaries", "bt709",
          "-color_trc", "bt709", "-colorspace", "bt709"],
         {"color_space": "bt709"}),
        ("prores.mov", "video/quicktime", "prores",
         ["-c:v", "prores_ks", "-profile:v", "2", "-pix_fmt", "yuv422p10le"],
         {"pix_fmt": "yuv422p10le"}),
        ("theora.ogv", "video/ogg", "theora", ["-c:v", "libtheora"], {}),
        ("vp8.webm", "video/webm", "vp8",
         ["-c:v", "libvpx", "-color_primaries", "smpte170m",
          "-color_trc", "smpte170m", "-colorspace", "smpte170m"],
         {"color_space": "smpte170m"}),
    )
    for name, mime, codec, encode, expected_tags in videos:
        data = ffmpeg(name, "testsrc2=size=640x480:rate=12", ["-t", "1", "-an", *encode])
        stream = probe(directory / name)["streams"][0]
        assert stream["codec_name"] == codec and all(stream.get(k) == v for k, v in expected_tags.items()), stream
        fixtures[name] = (mime, data)

    unsupported = (
        ("animated.webp", "image/webp", ["-t", "0.5", "-c:v", "libwebp_anim"]),
        ("animated.apng", "image/apng", ["-t", "0.5", "-f", "apng"]),
        ("still.bmp", "image/bmp", ["-frames:v", "1"]),
        ("still.tiff", "image/tiff", ["-frames:v", "1"]),
        ("still.avif", "image/avif", ["-frames:v", "1", "-c:v", "libaom-av1", "-cpu-used", "8"]),
        ("legacy.avi", "video/x-msvideo", ["-t", "0.5", "-c:v", "mpeg4"]),
    )
    for name, mime, encode in unsupported:
        fixtures[name] = (mime, ffmpeg(name, "testsrc2=size=640x480:rate=12", encode))
    return fixtures, {name for name, _, _ in unsupported}
