# Backend test suite

Run from the SignalCraft checkout.

```sh
python3 tests/run_backends.py
python3 tests/run_backends.py --resume
```

The suite uses the existing Dockerized Rails tests with two workers and three passes by default. It checks schema synchronization and SQL constraints, runs the Store Sync mock storefront simulation, and verifies real queued media conversions in a disposable Compose project. It requires Docker Compose, Python 3, FFmpeg and ffprobe, local SignalCraft and FFmpeg images, plus the test Compose file in the adjacent SignalcraftCompose checkout. Use `--test-compose` for another test stack or `--skip-grav` if the local Grav container is unavailable. Rebuild the application image after changing backend code to exercise that code in the real media stage.

The isolated stack uses loopback ports, disposable fixtures and an internal provider network. The Store Sync test uses Symfony's mock client with a temporary SQLite database. No browser or live provider credentials are used.

`Testresults.md` contains stage results. Logs and the checkpoint are under `.runs/`. A detached runner and `--resume` let completed stages survive an interrupted agent session. Start a fresh run without `--resume` to recheck previously successful stages after code changes.

The media case exercises PNG/JPEG/WebP, CMYK and grayscale JPEG, progressive JPEG, 16-bit PNG with alpha, and PNG tagged with sRGB, Display P3 and Adobe RGB-compatible ICC profiles. Video inputs cover H.264, HEVC Main 10, VP8, VP9, AV1, ProRes and Theora, including BT.601-family, BT.709 and BT.2020/PQ tags. The suite checks acceptance, decoded output format and dimensions. It does not measure color-management fidelity. Animated image, BMP, TIFF, AVIF and legacy AVI inputs have explicit rejection expectations.

Use `SIGNALCRAFT_VERSION` and `FFMPEG_VERSION` to pick locally built images. The selected versions are saved in the checkpoint. The media suite requires the static WebP changes in both SignalCraft and its companion [FFmpeg service](https://github.com/Rionquosue/FFMPEG_container).

The separate audio stage uploads WAV (PCM), MP3, M4A (AAC), raw AAC, FLAC, Ogg Vorbis, and Ogg Opus and checks the container's MP3, M4A and Opus outputs. AIFF and WMA are expected rejections. The same stage checks H.264/AAC in both MP4 and MKV. The mock Mastodon check creates a draft through the post endpoint and publishes each audio input to a local fake server, comparing its received bytes and MIME type.

The resolution stage uses valid, generated images and short H.264 clips from 1×1 to 8K, including odd sizes, portrait, panorama and tall inputs. It checks the 16,777,216-pixel input ceiling, the 64 MiB decoded PNG preview boundary, and the 16–4096 output dimension range. It probes the actual preview dimensions, performs a 4K recovery transcode after rejected jobs, and checks that no application or encoder container restarted.

The social transcode matrix checks every pairing of eight source sizes and twelve destinations, plus nine crop-to-fill variants. Destinations include 1024×576, 1920×1080, 1080×1920, 1080×1350, 1080×1080, and smaller landscape, portrait, 4:5 and square sizes. Its disposable Compose project raises the input limit to 40 million pixels only for that stage. The regular resolution stage separately tests the default ceiling and 8K rejection.

The automatic publishing stage uses real FFmpeg jobs and local mock TikTok, Bluesky, X and YouTube APIs. It checks converted upload bytes, the independently encoded crop preview, approval and regeneration, and the original framing of a separate destination. Build the companion FFmpeg service with the positioned crop changes before running this stage. To run it alone:

```sh
FFMPEG_VERSION=video-crop-tests bash tests/automatic_publish.sh ../SignalcraftCompose/tests.yaml
```
