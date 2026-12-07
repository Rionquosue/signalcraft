#!/usr/bin/env python3
"""Run bounded backend checks and keep a durable per-stage checkpoint."""
import argparse
import datetime
import fcntl
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import time

TESTS = Path(__file__).resolve().parent
REPO = TESTS.parent
RUNS = TESTS / ".runs"
REPORT = TESTS / "Testresults.md"


def write_checkpoint(path, state):
    temporary = path.with_suffix(".tmp")
    temporary.write_text(json.dumps(state, indent=2) + "\n")
    temporary.replace(path)


def append_report(text):
    with REPORT.open("a") as report:
        report.write(text + "\n")


def stages(rounds, test_compose, include_grav):
    compose = ["docker", "compose", "-f", test_compose]
    rails = [*compose, "run", "--rm", "-e", "PARALLEL_WORKERS=2", "tests", "sh", "-ec"]
    tasks = [
        ("Prepare test database", [*rails, 'mkdir -p "$HOME"; bin/rails db:create db:migrate'], 180),
    ]
    for index in range(1, rounds + 1):
        tasks.append((f"Rails backend and mock providers, round {index}",
                      [*rails, 'mkdir -p "$HOME"; bin/rails test'], 300))
    tasks.extend([
        ("Plain Ruby libraries", [*rails, 'mkdir -p "$HOME"; ruby -Ilib -Itest -e '
         "'Dir[\"test/lib/**/*_test.rb\"].each { |file| require File.expand_path(file) }'"], 120),
        ("Schema synchronization", [*rails, 'mkdir -p "$HOME"; ruby bin/check-schema-sync'], 45),
        ("SQL schema constraints", ["bash", str(TESTS / "schema_constraints.sh"), test_compose], 180),
        ("Isolated deployment and real FFmpeg", ["bash", str(TESTS / "real_ffmpeg.sh")], 600),
        ("Image and video resolution limits", ["bash", str(TESTS / "real_ffmpeg.sh"), "resolution"], 610),
        ("8K and social video transcode matrix", ["bash", str(TESTS / "real_ffmpeg.sh"), "social"], 1000),
        ("Audio encoding and MP4/MKV containers", ["bash", str(TESTS / "real_ffmpeg.sh"), "audio"], 600),
        ("Automatic publishing conversions and crop approval",
         ["bash", str(TESTS / "automatic_publish.sh"), test_compose], 250),
        ("Audio posts through the mock Mastodon API", [*rails, 'mkdir -p "$HOME"; '
         'bin/rails test test/addons/mastodon_test.rb -n /audio/'], 120),
    ])
    if include_grav:
        tasks.append(("Store Sync referral attribution with 90 days of mock storefronts",
                      ["bash", "-ec", 'docker exec -i wingspread php < tests/store_referrals.php'], 120))
    return tasks


def summary(log, name, code):
    lines = log.read_text(errors="replace").splitlines()
    if code:
        return "See the stage log for diagnostics."
    if name.startswith("Store Sync referral"):
        try:
            totals = json.loads("\n".join(lines))["totals"]
        except (ValueError, KeyError):
            return "See the stage log for aggregate data."
        return (f"{totals['page_views']} views, {totals['outbound_clicks']} clicks, "
                f"{totals['matched_gumroad_sales']} matched Gumroad sales; "
                f"{totals['jinxxy_sales_from_mock']} Jinxxy orders and "
                f"{totals['itch_sales_from_mock']} itch.io sales.")
    if name == "SQL schema constraints":
        return f"{sum(line.startswith('NOTICE:  PASS ') for line in lines)} SQL integrity checks passed."
    markers = (" runs, ", "Schema in sync", "ALL TESTS PASSED")
    return " ".join(line for line in lines if line.startswith("PASS ") or any(marker in line for marker in markers))[:1200]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rounds", type=int, choices=range(1, 6), default=3)
    parser.add_argument("--resume", action="store_true")
    parser.add_argument("--skip-grav", action="store_true")
    parser.add_argument("--test-compose", default=os.getenv(
        "SC_TEST_COMPOSE", str(REPO.parent / "SignalcraftCompose/tests.yaml")))
    args = parser.parse_args()
    RUNS.mkdir(exist_ok=True)
    if not REPORT.exists():
        REPORT.write_text("# Backend test results\n\nResults include completed and failed stages. Full logs are in tests/.runs/.\n")
    checkpoint = RUNS / "checkpoint.json"
    with (RUNS / "runner.lock").open("w") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            print("The backend suite is already running.", file=sys.stderr)
            return 2
        if args.resume and checkpoint.exists():
            state = json.loads(checkpoint.read_text())
        else:
            started = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%d-%H%M%S")
            state = {"id": started, "results": {}, "rounds": args.rounds,
                     "test_compose": str(Path(args.test_compose).resolve()), "include_grav": not args.skip_grav}
            revision = subprocess.check_output(["git", "rev-parse", "--short", "HEAD"], cwd=REPO, text=True).strip()
            append_report(f"\n## Run {started} UTC\n\nBaseline commit {revision}.\n")
        image_versions = state.setdefault("image_versions", {})
        for variable in ("SIGNALCRAFT_VERSION", "FFMPEG_VERSION"):
            if variable in os.environ:
                image_versions[variable] = os.environ[variable]
        write_checkpoint(checkpoint, state)
        log_dir = RUNS / state["id"]
        log_dir.mkdir(exist_ok=True)
        tasks = stages(state["rounds"], state["test_compose"], state["include_grav"])
        for index, (name, command, timeout) in enumerate(tasks, 1):
            if state["results"].get(name) == 0:
                continue
            stamp = datetime.datetime.now(datetime.timezone.utc).strftime("%H%M%S")
            log = log_dir / f"{index:02d}-{stamp}.log"
            print(f"Running {name}", flush=True)
            started = time.monotonic()
            with log.open("w") as out:
                try:
                    with subprocess.Popen(
                        command, stdout=out, stderr=subprocess.STDOUT, cwd=REPO,
                        env={**os.environ, **image_versions, "SC_SUITE_LOG_DIR": str(log_dir)},
                        start_new_session=True,
                    ) as process:
                        try:
                            code = process.wait(timeout=timeout)
                        except subprocess.TimeoutExpired:
                            print(f"Stage exceeded {timeout} seconds.", file=out, flush=True)
                            os.killpg(process.pid, signal.SIGTERM)
                            try:
                                process.wait(timeout=30)
                            except subprocess.TimeoutExpired:
                                os.killpg(process.pid, signal.SIGKILL)
                            code = 124
                except OSError as error:
                    print(str(error), file=out)
                    code = 127
            detail = summary(log, name, code)
            status = "PASS" if code == 0 else f"FAIL ({code})"
            elapsed = round(time.monotonic() - started, 1)
            line = f"- **{status}** {name} ({elapsed}s). {detail} [Log]({log.relative_to(TESTS)})"
            append_report(line)
            print(line, flush=True)
            state["results"][name] = code
            write_checkpoint(checkpoint, state)
        failures = sum(code != 0 for code in state["results"].values())
        state["complete"] = failures == 0
        write_checkpoint(checkpoint, state)
        append_report(f"\n{len(tasks) - failures}/{len(tasks)} stages passed.\n")
        return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
