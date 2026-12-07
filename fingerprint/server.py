"""Private, bounded fingerprint service for validated media."""
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
from pathlib import Path

import cv2
import numpy as np
from PIL import Image, ImageOps

from orb import encode, feature, similarity

ROOT = Path("/library").resolve()
Image.MAX_IMAGE_PIXELS = 40_000_000


def fingerprint(path, kind):
    path = (ROOT / path).resolve(strict=True)
    if not path.is_relative_to(ROOT) or not path.is_file():
        raise ValueError("invalid library file")
    if kind == "image":
        with Image.open(path) as source:
            image = ImageOps.exif_transpose(source)
            image.thumbnail((768, 768))
            return [encode(feature(np.asarray(image.convert("L"))))]
    if kind != "video":
        raise ValueError("invalid media kind")
    video = cv2.VideoCapture(str(path))
    frames = []
    try:
        count = int(video.get(cv2.CAP_PROP_FRAME_COUNT))
        if count <= 0:
            return []
        for index in sorted({round((count - 1) * t / 7) for t in range(1, 7)}):
            video.set(cv2.CAP_PROP_POS_FRAMES, index)
            ok, frame = video.read()
            if not ok:
                continue
            height, width = frame.shape[:2]
            scale = min(1, 768 / max(height, width))
            gray = cv2.cvtColor(cv2.resize(frame, (max(1, int(width * scale)), max(1, int(height * scale)))), cv2.COLOR_BGR2GRAY)
            frames.append(encode(feature(gray)))
    finally:
        video.release()
    return frames


class Handler(BaseHTTPRequestHandler):
    def do_POST(self):
        try:
            size = int(self.headers.get("Content-Length", "0"))
            if not 0 < size <= 8_000_000:
                raise ValueError("invalid size")
            data = json.loads(self.rfile.read(size))
            kind = data["kind"]
            if self.path == "/fingerprint":
                result = {"frames": fingerprint(data["path"], kind)}
            elif self.path == "/compare":
                threshold = 12 if kind == "image" else 3
                matches = []
                for key, value in data["candidates"].items():
                    score = similarity(data["frames"], value, kind)
                    if score >= threshold:
                        matches.append(key)
                result = {"matches": matches}
            else:
                self.send_error(404)
                return
        except (ValueError, OSError, KeyError, TypeError, cv2.error):
            self.send_error(422)
            return
        body = json.dumps(result).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


if __name__ == "__main__":
    HTTPServer(("0.0.0.0", 8090), Handler).serve_forever()
