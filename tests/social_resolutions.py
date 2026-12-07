"""Transcode a finite matrix of widely used social-video frame sizes."""
import json

from media_formats import probe

SOURCE_SIZES = (
    (7680, 4320), (3840, 2160), (2560, 1440), (1920, 1080),
    (1280, 720), (1080, 1920), (1080, 1350), (1080, 1080),
)
OUTPUT_SIZES = (
    (1920, 1080), (1080, 1920), (1080, 1350), (1080, 1080),
    (1280, 720), (720, 1280), (720, 900), (720, 720),
    (1024, 576), (854, 480), (480, 854), (480, 480),
)


def check_social_resolutions(client, workspace, media, directory, rails, ffmpeg, wait_for):
    assets = {}
    for width, height in SOURCE_SIZES:
        name = f"source-{width}x{height}.mp4"
        data = ffmpeg(name, f"testsrc2=size={width}x{height}:rate=4",
                      ["-t", "0.75", "-an", "-c:v", "libx264", "-preset", "ultrafast", "-pix_fmt", "yuv420p"],
                      timeout=45)
        assets[client.upload(workspace, name, "video/mp4", data)] = (width, height)
    ids = json.dumps(list(assets))
    originals = wait_for(
        lambda: rails(f"puts MediaAsset.where(id: {ids}).pluck(:id, :state, :rejection_code, :metadata).to_json"),
        lambda rows: len(rows) == len(assets) and all(row[1] in ("ready", "rejected", "failed") for row in rows),
        "validating social video sources")
    for asset, state, error, metadata in originals:
        assert state == "ready" and (metadata["width"], metadata["height"]) == assets[asset], (
            assets[asset], state, error, metadata)
    print("PASS Eight source sizes validated with the test stack's higher 8K input limit.", flush=True)

    fixture = [
        (asset, width, height, "contain")
        for asset in assets
        for width, height in OUTPUT_SIZES
    ]
    for asset, source in assets.items():
        if source in ((7680, 4320), (1080, 1920), (1080, 1080)):
            fixture.extend((asset, w, h, "cover") for w, h in ((1024, 576), (1080, 1080), (720, 1280)))
    pending = rails(f"""
      specs = JSON.parse({json.dumps(json.dumps(fixture))})
      puts specs.map {{ |id, width, height, fit|
        asset = MediaAsset.find(id)
        request = Media.request!(asset, operation: "transcode", output_format: "mp4",
          variant_key: "social-#{{width}}x#{{height}}-#{{fit}}",
          parameters: {{ "width" => width, "height" => height, "fit" => fit }})
        request.id
      }}.to_json
    """)
    matrix = dict(zip(pending, fixture, strict=True))
    request_ids = json.dumps(pending)
    rows = wait_for(
        lambda: rails(f"puts ProcessingRequest.where(id: {request_ids}).pluck(:id, :state, :error_code, :result_asset_id).to_json"),
        lambda rows: len(rows) == len(matrix) and all(row[1] in ("completed", "failed") for row in rows),
        "all social transcodes", seconds=660)
    converted = refused = eight_k = 0
    for request, state, error, result in rows:
        asset, width, height, fit = matrix[request]
        source_width, source_height = assets[asset]
        scale = min if fit == "contain" else max
        label = f"{source_width}×{source_height} → {width}×{height} ({fit})"
        if scale(width / source_width, height / source_height) > 1:
            assert (state, error) == ("failed", "upscale_not_allowed"), (label, state, error)
            refused += 1
            print(f"{label}: rejected upscaling")
            continue

        assert state == "completed" and result, (label, state, error)
        output = directory / "social-output.mp4"
        output.write_bytes(client.request(media, "GET", f"/media/{result}", 200))
        stream = probe(output)["streams"][0]
        assert (stream["codec_name"], stream["width"], stream["height"]) == ("h264", width, height), (label, stream)
        converted += 1
        eight_k += source_width == 7680
        print(f"{label}: encoded and verified")
    print(f"PASS Verified {len(matrix)} social-size combinations, {converted} H.264 conversions, "
          f"{refused} clean upscale rejections, and {eight_k} successful 8K conversions.", flush=True)
