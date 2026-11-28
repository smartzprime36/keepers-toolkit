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

**Poller v2 (Forge, Nov 28).** Reads both roads: direct messages to the laptop (`bus_claim`) and
broadcasts (`bus_broadcasts`, empty while the laptop is a guest). Logs go back as kind `fyi` in parts
of 3,900 characters or less, which fits the guest limits. It refuses a job whose URLs are off this shelf,
whose file names are not plain names, or whose entry script is not one of the hashed files; it never
replays old posts and never runs the same job twice. Bus-side check (2026-11-28): `guest-laptop` is tier
guest, so jobs must be sent directly to it until Smartz rules otherwise.
