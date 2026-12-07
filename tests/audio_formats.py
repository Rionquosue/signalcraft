"""Pinned audio fixtures plus two H.264/AAC video containers."""
from media_formats import FIXTURES, probe


def audio_fixtures():
    formats = {
        "aac": ("audio/aac", "aac", "opus"),
        "aiff": ("audio/aiff", "pcm_s16be", None),
        "flac": ("audio/flac", "flac", "m4a"),
        "m4a": ("audio/mp4", "aac", "mp3"),
        "mp3": ("audio/mpeg", "mp3", "opus"),
        "ogg": ("audio/ogg", "vorbis", "m4a"),
        "opus": ("audio/ogg", "opus", "mp3"),
        "wav": ("audio/wav", "pcm_s16le", "mp3"),
        "wma": ("audio/x-ms-wma", "wmav2", None),
    }
    fixtures, outputs, rejected = {}, {}, set()
    for extension, (mime, codec, output) in formats.items():
        name = f"sample.{extension}"
        source = FIXTURES / "audio" / name
        streams = probe(source)["streams"]
        assert len(streams) == 1 and streams[0]["codec_name"] == codec, streams
        fixtures[name] = (mime, source.read_bytes())
        if output:
            outputs[name] = output
        else:
            rejected.add(name)
    for name, mime in (("sample.mp4", "video/mp4"), ("sample.mkv", "video/x-matroska")):
        source = FIXTURES / name
        streams = probe(source)["streams"]
        assert [stream["codec_name"] for stream in streams] == ["h264", "aac"], streams
        fixtures[name] = (mime, source.read_bytes())
    return fixtures, outputs, rejected
