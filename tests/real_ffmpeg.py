"""Exercise real media upload, processing and serving on disposable services."""
import concurrent.futures
import html
import http.client
import json
from pathlib import Path
import re
import subprocess
import sys
import time
from urllib.parse import urlencode

from audio_formats import audio_fixtures
from media_formats import additional_fixtures, probe
from resolution_cases import check_resolutions
from social_resolutions import check_social_resolutions

fixture_directory, project, web_address, media_address, mode = sys.argv[1:]
directory = Path(fixture_directory)
web, media = (int(address.rsplit(":", 1)[1]) for address in (web_address, media_address))
password = "disposable fixture passphrase"


def rails(script):
    command = ["docker", "compose", "-p", project, "-f", str(directory / "compose.yaml"),
               "-f", str(directory / "suite.yaml"), "exec", "-T", "web", "./bin/rails", "runner", "-"]
    output = subprocess.check_output(command, input=script, text=True, timeout=25)
    return json.loads(output.splitlines()[-1])


class Client:
    def __init__(self):
        self.cookies = {}
        self.csrf = None

    def request(self, port, method, route, status, body=None, headers=None):
        headers = {"Host": "signalcraft.localhost", **(headers or {})}
        if self.cookies:
            headers["Cookie"] = "; ".join(f"{k}={v}" for k, v in self.cookies.items())
        if self.csrf:
            headers["X-CSRF-Token"] = self.csrf
        conn = http.client.HTTPConnection("127.0.0.1", port, timeout=15)
        try:
            conn.request(method, route, body, headers)
            response = conn.getresponse()
            data = response.read()
            for key, value in response.getheaders():
                if key.lower() == "set-cookie":
                    name, cookie = value.split(";", 1)[0].split("=", 1)
                    self.cookies[name] = cookie
            assert response.status == status, (
                f"{method} {route}: expected {status}, got {response.status} "
                f"({response.getheader('Content-Type', '')})"
            )
            return data
        finally:
            conn.close()

    def login(self, email):
        form = self.request(web, "GET", "/session/new", 200).decode()
        token = re.search(r'name="authenticity_token" value="([^"]+)"', form).group(1)
        payload = urlencode({"authenticity_token": html.unescape(token),
                             "email": email, "password": password})
        self.request(web, "POST", "/session", 302, payload,
                     {"Content-Type": "application/x-www-form-urlencoded"})
        page = self.request(web, "GET", "/media", 200).decode()
        self.csrf = re.search(r'name="csrf-token" content="([^"]+)"', page).group(1)

    def start(self, workspace, name, content_type, size, status=201):
        headers = {"Content-Type": "application/json", "Accept": "application/json"}
        return json.loads(self.request(media, "POST", "/uploads", status, json.dumps({
            "workspace_id": workspace, "byte_size": size, "content_type": content_type,
            "filename": name,
        }), headers))

    def upload(self, workspace, name, content_type, data):
        headers = {"Content-Type": "application/json", "Accept": "application/json"}
        session = self.start(workspace, name, content_type, len(data))
        base = f"/uploads/{session['id']}"
        size = session["chunk_size"]
        chunks = [data[offset:offset + size] for offset in range(0, len(data), size)]
        assert len(chunks) == session["expected_chunks"]
        if name == "large.png":
            assert len(chunks) > 1, "large PNG must exercise a multi-chunk upload"
        self.request(media, "POST", f"{base}/complete", 409, None, headers)
        for seq, chunk in enumerate(chunks):
            target = f"{base}/chunks/{seq}"
            binary = {"Content-Type": "application/octet-stream"}
            self.request(media, "PUT", target, 201, chunk, binary)
            self.request(media, "PUT", target, 204, chunk, binary)
            if seq == 0:
                conflict = bytes([chunk[0] ^ 1]) + chunk[1:]
                self.request(media, "PUT", target, 409, conflict, binary)
        status = json.loads(self.request(media, "GET", base, 200, None, headers))
        assert status["received"] == list(range(len(chunks))), status
        def complete():
            client = Client()
            client.cookies = self.cookies.copy()
            client.csrf = self.csrf
            return json.loads(client.request(media, "POST", f"{base}/complete", 200, None, headers))

        if name == "uhd.png":
            with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
                pending = [pool.submit(complete) for _ in range(2)]
                completed, replay = [request.result() for request in pending]
            assert completed["asset_id"] == replay["asset_id"], (completed, replay)
            status = json.loads(self.request(media, "GET", base, 200, None, headers))
            assert status["completed"] and not status["received"], status
            self.request(media, "PUT", f"{base}/chunks/0", 409, chunks[0],
                         {"Content-Type": "application/octet-stream"})
            print("PASS Parallel upload completion replays shared one result; late chunk rejected.", flush=True)
        else:
            completed = complete()
        assert completed["asset_id"] == session["asset_id"], completed
        again = json.loads(self.request(media, "POST", f"{base}/complete", 200, None, headers))
        assert again["asset_id"] == completed["asset_id"], again
        return completed["asset_id"]


def ffmpeg(name, source, args, timeout=20):
    output = directory / name
    subprocess.run(["ffmpeg", "-nostdin", "-hide_banner", "-loglevel", "error",
                    "-filter_threads", "1", "-f", "lavfi", "-i", source,
                    *args, "-threads", "1", str(output)], check=True, timeout=timeout)
    return output.read_bytes()


def wait_for(fetch, done, label, seconds=200):
    deadline = time.monotonic() + seconds
    while True:
        result = fetch()
        if done(result):
            return result
        assert time.monotonic() < deadline, f"{label} timed out: {result}"
        time.sleep(2)


def main():
    workspace, other_workspace = rails(f"""
      ids = %w[owner other].map do |name|
        u = User.create!(email: "#{{name}}@example.test", display_name: name, password: "{password}")
        w = Workspace.create!(name: name, media_quota_bytes: 20_000_000)
        Membership.create!(workspace: w, user: u, role: "owner")
        w.id
      end
      puts ids.to_json
    """)
    if mode in ("resolution", "social"):
        client = Client()
        client.login("owner@example.test")
        check = check_social_resolutions if mode == "social" else check_resolutions
        check(client, workspace, media, directory, rails, ffmpeg, wait_for)
        return
    audio_stage = mode == "audio"
    audio_outputs = {}
    if audio_stage:
        fixtures, audio_outputs, rejected = audio_fixtures()
    else:
        fixtures = {
            "wide.png": ("image/png", ffmpeg("wide.png", "testsrc2=size=640x480", ["-frames:v", "1"])),
            "large.png": ("image/png", ffmpeg("large.png", "testsrc2=size=800x600,noise=alls=65:allf=u",
                                           ["-frames:v", "1"])),
            "short.webm": ("video/webm", ffmpeg("short.webm", "testsrc2=size=640x480:rate=12",
                                              ["-t", "1.2", "-an", "-c:v", "libvpx-vp9"])),
            "moving.webm": ("video/webm", ffmpeg("moving.webm", "testsrc2=size=800x600:rate=16",
                                               ["-t", "1.5", "-an", "-c:v", "libvpx-vp9"])),
            "tone.wav": ("audio/wav", ffmpeg("tone.wav", "sine=frequency=440", ["-t", "1.2"])),
            "invalid.png": ("image/png", b"not a valid image"),
        }

        source = Path(__file__).with_name("fixtures")
        fixtures.update({
            "sample.jpeg": ("image/jpeg", (source / "sample.jpeg").read_bytes()),
            "sample.webp": ("image/webp", (source / "sample.webp").read_bytes()),
            "sample.gif": ("image/gif", (source / "sample.gif").read_bytes()),
            "sample.mov": ("video/quicktime", (source / "sample.mov").read_bytes()),
        })
        extra, rejected = additional_fixtures(ffmpeg, directory)
        fixtures.update(extra)
        rejected.update({"invalid.png", "sample.gif"})
    client, other = Client(), Client()
    client.login("owner@example.test")
    other.login("other@example.test")
    for number in range(2):
        other.start(other_workspace, f"limit-{number}.png", "image/png", 1)
    other.start(other_workspace, "limit-2.png", "image/png", 1, status=429)
    print("PASS Third unfinished upload receives HTTP 429 at the configured limit.", flush=True)

    def upload(item):
        name, (mime, data) = item
        uploader = Client()
        uploader.cookies = client.cookies.copy()
        uploader.csrf = client.csrf
        return name, uploader.upload(workspace, name, mime, data)

    with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
        assets = dict(pool.map(upload, fixtures.items()))
    print(f"PASS {len(assets)} fixture uploads with two concurrent clients, including multi-chunk, "
          "conflict and replay checks.", flush=True)
    id_array = json.dumps(list(assets.values()))
    states = wait_for(
        lambda: rails(f"puts MediaAsset.where(id: {id_array}).pluck(:id, :state).to_h.to_json"),
        lambda rows: len(rows) == len(assets) and
        all(state in ("ready", "rejected", "failed") for state in rows.values()),
        "original validation")
    for name, asset in assets.items():
        assert states[asset] == ("rejected" if name in rejected else "ready"), (name, states[asset])
    print(f"PASS {len(assets) - len(rejected)} originals verified through FFmpeg; "
          f"{len(rejected)} corrupt or unsupported inputs rejected.", flush=True)

    for name, asset in assets.items():
        if name in rejected:
            continue
        route = f"/media/{asset}"
        data = fixtures[name][1]
        assert client.request(media, "GET", route, 200) == data
        assert client.request(media, "GET", route, 206, headers={"Range": "bytes=3-18"}) == data[3:19]
        client.request(media, "GET", route, 416, headers={"Range": f"bytes={len(data)}-"})
        other.request(media, "GET", route, 404)
    print("PASS Original byte fidelity, valid and unsatisfiable ranges, and cross-workspace isolation.",
          flush=True)

    specs = {}
    dimensions = {"width": 320, "height": 240, "fit": "contain"}
    for name, asset in assets.items():
        if name in rejected:
            continue
        mime = fixtures[name][0]
        if mime.startswith("video/"):
            output = "webm" if name == "sample.mov" else "mp4"
            specs[asset] = ["transcode", output, dimensions]
        elif mime.startswith("audio/"):
            specs[asset] = ["extract_audio", audio_outputs.get(name, "mp3"), {}]
        else:
            output = "jpg" if name in {"wide.png", "large.png"} else "png"
            specs[asset] = ["resize", output, dimensions]

    requests = rails(f"""
      specs = JSON.parse({json.dumps(json.dumps(specs))})
      results = specs.to_h do |id, (operation, format, parameters)|
        asset = MediaAsset.find(id)
        options = {{operation: operation, output_format: format, variant_key: "integration", parameters: parameters}}
        request = Media.request!(asset, **options)
        raise "duplicate variant request" unless Media.request!(asset, **options).id == request.id
        [id, request.id]
      end
      puts results.to_json
    """)
    request_ids = json.dumps(list(requests.values()))
    thumbnails = sum(mime.startswith(("image/", "video/"))
                     for name, (mime, _) in fixtures.items() if name not in rejected)
    results = wait_for(
        lambda: rails(f"""
          requests = ProcessingRequest.where(id: {request_ids}).or(
            ProcessingRequest.where(source_asset_id: {id_array}, variant_key: "thumbnail-480"))
          puts requests.pluck(:id, :state, :result_asset_id, :error_code).to_json
        """),
        lambda rows: len(rows) == len(specs) + thumbnails and all(row[1] in ("completed", "failed") for row in rows),
        "all conversions and automatic thumbnails")
    encoded = {}
    formats = {requests[asset]: spec[1] for asset, spec in specs.items()}
    variant_ids = json.dumps([row[2] for row in results if row[1] == "completed"])
    paths = rails(f"puts MediaAsset.where(id: {variant_ids}).pluck(:id, :library_path).to_h.to_json")
    for request, state, result, error in results:
        assert state == "completed" and result, (request, state, result, error)
        output = directory / "converted"
        output.write_bytes(client.request(media, "GET", f"/media/{result}", 200))
        encoded[request] = probe(output)["streams"]
        if request in formats:
            assert Path(paths[result]).suffix == "." + formats[request], paths[result]
        else:
            thumbnail = encoded[request][0]
            assert thumbnail["codec_name"] in ("mjpeg", "png") and thumbnail["width"] == 480, thumbnail
    for source, (_, fmt, size) in specs.items():
        streams = encoded[requests[source]]
        stream = streams[0]
        codecs = {"jpg": "mjpeg", "png": "png", "mp4": "h264", "mp3": "mp3",
                  "webm": "vp9", "m4a": "aac", "opus": "opus"}
        assert stream["codec_name"] == codecs[fmt], stream
        if fmt == "webm":
            assert len(streams) == 2 and streams[1]["codec_name"] == "opus", streams
        elif audio_stage and fmt == "mp4":
            assert len(streams) == 2 and streams[1]["codec_name"] == "aac", streams
        if size:
            assert (stream["width"], stream["height"]) == (size["width"], size["height"]), stream
    if audio_stage:
        print("PASS WAV, MP3, M4A, FLAC, AAC, Ogg Vorbis and Opus re-encoded to MP3, M4A or Opus; "
              "AIFF and WMA rejected. MP4 and MKV H.264/AAC inputs and output extensions verified.", flush=True)
    else:
        print("PASS PNG→JPEG, JPEG and WebP→PNG, VP9 WebM→H.264 MP4, "
              "H.264/AAC MOV→VP9/Opus WebM, WAV→MP3, and idempotent variant requests.", flush=True)
        print("PASS CMYK, grayscale, progressive JPEG, sRGB, Display P3 and Adobe RGB-compatible ICC inputs; "
              "16-bit and alpha PNG, VP8, AV1, ProRes, Theora, and 10-bit HEVC BT.2020/PQ. "
              f"ffprobe checked {len(specs)} conversions and {len(results) - len(specs)} thumbnails.", flush=True)


if __name__ == "__main__":
    main()
