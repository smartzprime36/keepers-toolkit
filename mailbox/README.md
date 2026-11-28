# The Mailbox Road — payload shelf

A second road to the Syndicate laptop that does not ride the tailnet.

**How it works.** The control plane is the team bus (authenticated): a job is a bus
broadcast from zoran-mini whose subject is `MAILBOX-JOB <id>` and whose body is a JSON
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
