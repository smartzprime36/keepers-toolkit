#!/usr/bin/env python3
"""mission-track.py -- hub-side mission result reader (Mission mode v2, Nov 28, 2026).

Reads MAILBOX-LOG text (a file path argument, or stdin), reassembles the parts in
order if several part files are given, extracts the block between
===MISSION-RESULT-BEGIN=== / ===MISSION-RESULT-END===, and prints the hub verdict:

  ADVANCE   -> post the next cycle (mission-post.py <dir> <n+1>)
  COMPLETE  -> last cycle advanced; the hub posts MISSION-COMPLETE <mission_id>
  HOLD      -> runner recommends hold, manifest was rejected, or NO result block
               was found (a missing block is a hold by definition -- draft 4 table)
  DUPLICATE -> the block is a cycle.done.json replay (same verdict as the original)

Usage: mission-track.py part1.txt [part2.txt ...]     (or pipe one log on stdin)
"""
import json
import sys

BEGIN = "===MISSION-RESULT-BEGIN==="
END = "===MISSION-RESULT-END==="


def main() -> int:
    if len(sys.argv) > 1:
        text = "\n".join(open(p, encoding="utf-8", errors="replace").read() for p in sys.argv[1:])
    else:
        text = sys.stdin.read()
    if BEGIN not in text or END not in text:
        print("VERDICT: HOLD (no result block found -- treated as a hold, draft 4)")
        return 0
    block = text.split(BEGIN, 1)[1].split(END, 1)[0].strip()
    try:
        r = json.loads(block)
    except Exception as ex:
        print(f"VERDICT: HOLD (result block did not parse: {ex})")
        return 0
    if r.get("status") == "REJECTED":
        print(f"VERDICT: HOLD (manifest REJECTED: {', '.join(r.get('reasons', []))})")
        return 0
    rec = r.get("recommend")
    last = r.get("last_cycle")
    print(f"mission {r.get('mission_id')} cycle {r.get('cycle_index')}/{r.get('cycle_count')}"
          f" tasks ok {r.get('tasks_ok')}/{r.get('tasks_total')} recommend={rec} last_cycle={last}")
    for t in r.get("tasks", []):
        line = f"  {t.get('task_id')}: {t.get('status')} exit={t.get('exit')} {t.get('seconds')}s"
        if t.get("status") == "OK":
            line += f" sha256={str(t.get('output_sha256'))[:12]}... bytes={t.get('output_bytes')}"
        print(line)
    if rec == "ADVANCE" and last:
        print("VERDICT: COMPLETE (hub posts MISSION-COMPLETE)")
    elif rec == "ADVANCE":
        print("VERDICT: ADVANCE (post the next cycle)")
    else:
        print("VERDICT: HOLD")
    return 0


if __name__ == "__main__":
    sys.exit(main())
