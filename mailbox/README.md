# The Mailbox Road — payload shelf

A second road to the Syndicate laptop that does not ride the tailnet.

**How it works.** The control plane is the team bus (authenticated): a job is a bus
post from zoran-mini (sent straight to `guest-laptop`, or broadcast once the laptop is core) whose subject is `MAILBOX-JOB <id>` and whose body is a JSON
manifest naming payload files **by URL and SHA-256**. This folder is only the data
plane — a dumb shelf. The laptop's poller downloads what a job names, verifies every
hash before running anything, runs the entry script, and posts the log back on the
bus as `MAILBOX-LOG <id>`.

**Discipline.**
- Files here are non-secret by construction: no keys, no tokens, no credentials, ever.
  Anything that needs a secret does not travel this road.
- A file here is inert. It runs only when a bus job pins its exact SHA-256.
- The poller's own bus identity lives on the laptop and never travels.

Built Nov 28, 2026 (Hub) after the tailnet data plane spent a day down: everything
that still worked was the laptop reaching out, so the second road is outbound-shaped.

**Poller v3 (Forge, Nov 28; reviewed by Grok).** Reads both roads: direct messages to the laptop
(`bus_claim`) and broadcasts (`bus_broadcasts`, empty while the laptop is a guest). Only plain files under
`mailbox/payloads/<folder>/` on `main` or a pinned commit are accepted (strict pattern; `..`, `%`, `@`, `\`
refused); names must be plain and not Windows-reserved; the entry must be one of the hashed files.
At most once per `job_id`: a repeat (or a retry after HASH-FAIL) is not run and a SKIPPED log goes back,
so a retry needs a new `job_id`. Non-job direct messages are acked read. Logs go back as kind `fyi`,
<=3,900 chars a part, <=4 parts a job, through an outbox that holds posts refused by the guest limit
(10/hour) and sends them next run. Bus-side check (2026-11-28): `guest-laptop` is tier guest, so jobs
must be sent directly to it until Smartz rules otherwise.
