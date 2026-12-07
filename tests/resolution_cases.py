"""Bounded resolution tests using small byte-size, real media files."""
import json
import struct
import zlib

from media_formats import probe


def solid_png(width, height, alpha=False):
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    compressor = zlib.compressobj()
    pixel = b"\x20\x75\xaa\x80" if alpha else b"\x20\x75\xaa"
    row = b"\x00" + pixel * width
    data = b"".join(compressor.compress(row) for _ in range(height)) + compressor.flush()
    header = struct.pack(">IIBBBBB", width, height, 8, 6 if alpha else 2, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", data) + chunk(b"IEND", b"")


def check_resolutions(client, workspace, media, directory, rails, ffmpeg, wait_for):
    images = (
        ("pixel.png", 1, 1, False),
        ("odd.png", 17, 19, False),
        ("portrait.png", 480, 1920, False),
        ("panorama.png", 4096, 32, False),
        ("tower.png", 512, 8192, False),
        ("uhd.png", 3840, 2160, False),
        ("max-pixels.png", 4096, 4096, False),
        ("rgba-limit.png", 4096, 4096, True),
        ("past-pixel-limit.png", 4097, 4096, False),
    )
    videos = (
        ("tiny.mp4", 16, 16),
        ("odd.mp4", 17, 19),
        ("small.mp4", 32, 18),
        ("portrait.mp4", 720, 1280),
        ("uhd.mp4", 3840, 2160),
        ("8k.mp4", 7680, 4320),
    )
    assets = {}
    for name, width, height, alpha in images:
        data = solid_png(width, height, alpha)
        assets[name] = (client.upload(workspace, name, "image/png", data), width, height)
    for name, width, height in videos:
        pixel_format = "yuv444p" if width % 2 or height % 2 else "yuv420p"
        data = ffmpeg(name, f"color=c=blue:size={width}x{height}:rate=4,format={pixel_format}",
                      ["-t", "1", "-an", "-c:v", "libx264", "-preset", "ultrafast", "-pix_fmt", pixel_format])
        input_stream = probe(directory / name)["streams"][0]
        assert (input_stream["width"], input_stream["height"]) == (width, height), input_stream
        assets[name] = (client.upload(workspace, name, "video/mp4", data), width, height)
    print(f"PASS Submitted {len(assets)} image and video resolution cases.", flush=True)

    ids = json.dumps([entry[0] for entry in assets.values()])
    rows = wait_for(
        lambda: rails(f"puts MediaAsset.where(id: {ids}).pluck(:id, :state, :rejection_code, :metadata).to_json"),
        lambda rows: len(rows) == len(assets) and all(row[1] in ("ready", "rejected", "failed") for row in rows),
        "validating resolution fixtures")
    by_id = {row[0]: row[1:] for row in rows}
    for name, (asset, width, height) in assets.items():
        state, reason, metadata = by_id[asset]
        if name in ("past-pixel-limit.png", "8k.mp4"):
            assert (state, reason) == ("rejected", "dimensions_exceeded"), (name, state, reason)
            client.request(media, "GET", f"/media/{asset}", 404)
        else:
            assert state == "ready", (name, state, reason)
            assert (metadata["width"], metadata["height"]) == (width, height), (name, metadata)
    print("PASS Exact input dimensions retained from 1×1 to 16,777,216 pixels; oversized PNG and 8K MP4 rejected.",
          flush=True)

    preview_names = {"panorama.png", "tower.png", "uhd.png", "max-pixels.png",
                     "tiny.mp4", "odd.mp4", "small.mp4", "portrait.mp4", "uhd.mp4"}
    by_source = {value[0]: name for name, value in assets.items()}
    previews = wait_for(
        lambda: rails(f"""puts ProcessingRequest.where(source_asset_id: {ids}, variant_key: Media::THUMBNAIL_KEY)
          .pluck(:source_asset_id, :state, :error_code, :result_asset_id, :parameters).to_json"""),
        lambda rows: preview_names.issubset({by_source[row[0]] for row in rows})
        and all(row[1] in ("completed", "failed") for row in rows), "resolution thumbnails")
    assert {by_source[row[0]] for row in previews} == preview_names, previews
    rgba = assets["rgba-limit.png"][0]
    assert client.request(media, "GET", f"/media/{rgba}", 206, headers={"Range": "bytes=0-7"}) == b"\x89PNG\r\n\x1a\n"
    print("PASS The exact 64 MiB RGBA source remains readable without queuing an unsafe preview.", flush=True)

    def decoded(asset):
        result = directory / "resolution-output"
        result.write_bytes(client.request(media, "GET", f"/media/{asset}", 200))
        stream = probe(result)["streams"][0]
        return stream["width"], stream["height"]

    for source, state, error, result, params in previews:
        name = by_source[source]
        assert state == "completed", (name, state, error, params)
        width, height = decoded(result)
        assert (width, height) == (params["width"], params["height"]), (name, width, height, params)
        assert 16 <= width <= 480 and 16 <= height <= 4096, (name, width, height)
    print("PASS Nine previews decoded, including tiny video, 4K media, and extreme aspect ratios.", flush=True)

    source = assets["uhd.mp4"][0]
    invalid = rails(f"""
      asset = MediaAsset.find({json.dumps(source)})
      puts [15, 4097].map {{ |width| Media.request!(asset, operation: "transcode", output_format: "mp4",
        variant_key: "resolution-invalid-#{{width}}", parameters: {{ "width" => width, "height" => 16 }}).id }}.to_json
    """)
    invalid_ids = json.dumps(invalid)
    rejected_requests = wait_for(
        lambda: rails(f"puts ProcessingRequest.where(id: {invalid_ids}).pluck(:state, :error_code).to_json"),
        lambda rows: len(rows) == 2 and all(row[0] in ("completed", "failed") for row in rows),
        "rejecting out-of-range output dimensions")
    assert rejected_requests == [["failed", "invalid_parameter"]] * 2, rejected_requests
    print("PASS Requests for 15- and 4097-pixel output widths failed cleanly.", flush=True)

    request = rails(f"""
      asset = MediaAsset.find({json.dumps(source)})
      request = Media.request!(asset, operation: "transcode", output_format: "mp4",
        variant_key: "resolution-recovery", parameters: {{ "width" => 640, "height" => 360 }})
      puts request.id.to_json
    """)
    state, result, error = wait_for(
        lambda: rails(f"""r = ProcessingRequest.find({json.dumps(request)})
          puts [r.state, r.result_asset_id, r.error_code].to_json"""),
        lambda row: row[0] in ("completed", "failed"), "post-rejection 4K transcode")
    assert state == "completed" and decoded(result) == (640, 360), (state, error)
    print("PASS 4K MP4 transcoded to 640×360 after rejecting oversized inputs.", flush=True)
