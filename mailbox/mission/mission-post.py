#!/usr/bin/env python3
"""mission-post.py -- hub-side mission cycle stager (Mission mode v2, Nov 28, 2026).

Stages one cycle of a mission as a mailbox job:
- reads the mission definition from a mission dir:
    <mission-dir>/mission.json        (schema mission/2 template; cycle_index/job_id
                                       are rewritten for the requested cycle)
    <mission-dir>/task-*.ps1          (the task scripts named in mission.json)
- copies the payload set into ~/workspace/studio-ops/mailbox-road/payloads/<job_id>/
  (short shape: mission-runner.ps1 + mission.json + task scripts, entry = runner;
   long shape:  the detached template -- launch.ps1 entry, job.json work =
   mission-runner.ps1, plus worker.ps1 + bus-post.ps1)
- computes SHA-256 per file and writes manifest.json (the MAILBOX-JOB body) with
  raw.githubusercontent.com URLs for the keepers-toolkit mailbox payloads path,
  plus post-command.txt holding the exact bus-post.py invocation for the hub to run.

It does NOT post anything and does NOT push to GitHub. Deployment order (ruled
Nov 28): diagnose the road first, push payloads, then post the job.

Usage: mission-post.py <mission-dir> <cycle_index> [--shape short|long]
"""
import hashlib
import json
import shutil
import sys
from pathlib import Path

HERE = Path.home() / "workspace/studio-ops/mailbox-road"
RAW_BASE = "https://raw.githubusercontent.com/smartzprime36/keepers-toolkit/main/mailbox/payloads"


def sha256(p: Path) -> str:
    return hashlib.sha256(p.read_bytes()).hexdigest()


def main() -> int:
    if len(sys.argv) < 3:
        print(__doc__)
        return 2
    mdir = Path(sys.argv[1]).resolve()
    cycle = int(sys.argv[2])
    shape = "short"
    if "--shape" in sys.argv:
        shape = sys.argv[sys.argv.index("--shape") + 1]
    if shape not in ("short", "long"):
        print(f"bad shape: {shape}")
        return 2

    m = json.loads((mdir / "mission.json").read_text())
    if m.get("schema") != "mission/2":
        print("mission.json schema is not mission/2")
        return 1
    m["cycle_index"] = cycle
    m["job_id"] = f"{m['mission_id']}-c{cycle}"
    job_id = m["job_id"]

    stage = HERE / "payloads" / job_id
    if stage.exists():
        shutil.rmtree(stage)
    stage.mkdir(parents=True)

    files = []
    def add(src: Path, name: str):
        dest = stage / name
        shutil.copyfile(src, dest)
        files.append({"name": name, "url": f"{RAW_BASE}/{job_id}/{name}", "sha256": sha256(dest)})

    add(HERE / "mission" / "mission-runner.ps1", "mission-runner.ps1")
    (stage / "mission.json").write_text(json.dumps(m, indent=2))
    files.append({"name": "mission.json", "url": f"{RAW_BASE}/{job_id}/mission.json",
                  "sha256": sha256(stage / "mission.json")})
    for t in m["tasks"]:
        add(mdir / t["script"], t["script"])

    if shape == "long":
        job = {"job_id": job_id, "work": "mission-runner.ps1", "timeout_min": 120}
        (stage / "job.json").write_text(json.dumps(job, indent=2))
        files.append({"name": "job.json", "url": f"{RAW_BASE}/{job_id}/job.json",
                      "sha256": sha256(stage / "job.json")})
        for name in ("launch.ps1", "worker.ps1", "bus-post.ps1"):
            add(HERE / "detached" / name, name)
        entry = "launch.ps1"
    else:
        entry = "mission-runner.ps1"

    manifest = {"job_id": job_id, "entry": entry, "files": files, "args": []}
    (stage / "manifest.json").write_text(json.dumps(manifest, indent=2))
    body = json.dumps(manifest, separators=(",", ":"))
    (stage / "post-command.txt").write_text(
        "set -a; source ~/workspace/studio-ops/bus.env; set +a; "
        f"python3 ~/workspace/studio-ops/bus-post.py zoran-mini status 'MAILBOX-JOB {job_id}' "
        f"--body '{body}'\n"
        "NOTE: broadcast jobs must be FROM zoran-mini; bus-post.py posts as the hub agent.\n"
        "Push payloads/<job_id>/ to the keepers-toolkit repo under mailbox/payloads/ BEFORE posting.\n"
    )
    print(f"STAGED {job_id} shape={shape} files={len(files)} -> {stage}")
    print(f"manifest: {stage}/manifest.json")
    return 0


if __name__ == "__main__":
    sys.exit(main())
