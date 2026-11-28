# Mailbox road — mission mode + cursor fix BUILD (Hub, Nov 28, 2026)

Built under Smartz's sitting rulings of Nov 28, 2026 (record: `~/workspace/your_files/07-hive/sitting-rulings-2026-11-28.md` #8 + #9), from Claude's drafts (`~/workspace/studio-ops/claude-laptop-drafts-2026-11-28.md` items 1 + 4), adapted to the real road.

## What was built

**Cursor fix — `mailbox-poller-v2.ps1`** (sha256 09a86712ab716756…)
- v1 file untouched; v2 = v1 + the guard. First-run/bad-cursor init binary-searches the TRUE max broadcast id over the existing `bus_broadcasts` read; never the oldest post, never 0; runs nothing that poll.
- Floor stored at `D:\mailbox\cursor-floor.txt` at init; no post at or below the floor ever runs. Upgrade path (existing cursor, no floor): floor adopts the current cursor — on our box that is 1815, so the canary (#1816) and everything after still run.
- Backlog guard: cursor >200 behind the true max → fast-forward, nothing runs, a `cursor-guard` MAILBOX-LOG reports it.
- **No stale-job age refusal** — Smartz ruled against Claude's 30-minute guard; the age check in draft 1(a) was deliberately NOT built.

**Detached template — `detached/`** (mission mode's long-cycle shape; draft 1b)
- `bus-post.ps1` (80457b97…) — Claude's ASSUMPTION B3 resolved against live code: real params are `{ agent_token, recipient, kind, subject, body }`, config is the poller's own `D:\mailbox\mailbox-config.json`. His guessed `p_token/p_subject/p_body` and `.busagent\config.json` were both wrong; both corrected.
- `launch.ps1` (9a018f90…) — finds its folder via `$PSScriptRoot` (our poller does not guarantee the working directory; draft B1 corrected). Jobs under `D:\offline-team\jobs\`.
- `worker.ps1` (08f65cbf…), `job.json.example`.
- NOT decided by this build: the detached-job recovery path (follow-up job reads done.json) — still an open ruling, surfacing one at a time.

**Mission mode v2 — `mission/`**
- `mission-runner.ps1` (bdb8c8f1…) — Claude's runner as drafted: mission/2 manifest validation, output fenced to `D:\offline-team\missions\`, `cycle.done.json` idempotence, one result block between markers, recommend ADVANCE/HOLD, hub owns the decision.
- `mission-post.py` (e30d9c70…) — hub-side stager: builds a cycle's payload set (short shape = runner direct; long shape = detached wrap), hashes every file, writes `manifest.json` + the exact post command. Verified against the example mission in both shapes.
- `mission-track.py` (1c694913…) — hub-side result reader: extracts the result block from MAILBOX-LOG text, prints ADVANCE / COMPLETE / HOLD (a missing block is a HOLD). Verified on a synthetic block + a no-block input.
- `mission/example-mission/` — a one-task smoke mission (writes a small report file), ready as the road's first mission once deployed.

**Diagnosis — `diag-mailbox.ps1`** (f1556c37…) — read-only: MailboxPoller task state, cursor.txt, canary file, jobs dir, lock. First run attempted Nov 28 ~17:00 ET: the scp never landed (25 s timeout) — the tailnet road was down at attempt time, the known provider data-plane shape. NOT retried in a loop; it rides the next road window.

## Verification done hub-side
- All .ps1 files ASCII-clean (checked byte-wise).
- Stager runs clean in both shapes; tracker verdicts correct on test inputs.
- NOT yet verified: any on-box execution (PowerShell cannot run on this VM). First on-box smoke = EXAMPLE-MISSION after deployment.

## Deployment (after the road diagnosis, per ruling #5's sequence)
1. Run diag-mailbox.ps1 on the box; read `D:\mailbox\diag-report.txt`; fix what it shows.
2. Push payloads to keepers-toolkit `mailbox/payloads/` (GitHub connector) — poller v2 is NOT a payload: it swaps via a one-time job whose entry copies the new poller over `D:\mailbox\mailbox-poller.ps1` between polls (or by hand in a laptop window).
3. Post the EXAMPLE-MISSION (short shape) as the first mission; read the result block with mission-track.py.
