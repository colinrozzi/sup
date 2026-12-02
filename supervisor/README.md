# The supervisor (sup 0262)

A Wisp actor on each machine's node of the supervisors' field (doc/supervisors part 3). It takes
commands in `sup/<machine>`, runs actors in its daemon from manifests on GitHub, and posts what
happens. Built from the agent host's intake and actors code (experiment 0253, 0256).

## Commands and what comes back

Commands, in `sup/<machine>`, signed by a name in the config's `commanders`:

    sup.start    actor NAME, manifest URL
    sup.stop     actor NAME
    sup.restart  actor NAME [, manifest URL]    (a new URL is a deploy, an old one a rollback)
    sup.status   actor NAME

Each is acted on once, and one over an hour old when first read is refused. The supervisor
answers in `sup/<machine>`, signed as `sup.<machine>` and parented on the command: `sup.started`
(the Theater id, the manifest URL and its sha256), `sup.stopped`, `sup.status` (state, chain
head and count, manifest), or `sup.refused` with why.

An actor's life goes in `actors/<machine>/<name>`, each event parented on the one before, so one
run is one chain: `actor.started` (parent: its `sup.started`), `actor.events` (its new chain
entries each pass: hash, parent, type, size; Theater keeps no payloads), then `actor.stopped`,
`actor.exited` (it ended without a stop command) or `actor.crashed`.

## What a manifest may be

- **Where from:** a URL under one of the config's `manifests` prefixes
  (`https://raw.githubusercontent.com/colinrozzi/`), then `REPO/REF/PATH`, with REF a 40-hex
  commit or a tag `vN[.N...]`, never a branch, and PATH a `.toml`. The daemon's
  `[http] allowed_hosts` names only GitHub's hosts.
- **Kept:** the fetched manifest is kept under `sup-state/m/` and spawned from that copy, and its
  sha256 is in `sup.started`, so the field says exactly what ran.
- **Its handlers:** only the types in the config's `handlers` (without that line: `self timer
  filesystem message-server random`; not `http-client`, which could reach loopback services such
  as live and the node). Never `runtime`, which in Theater can spawn,
  stop and kill any actor and shut the runtime down, and never `process`, which runs programs as
  the daemon's user.
- **Read closed:** a manifest that says `path` or `type` anywhere other than its own
  `KEY = "..."` line (a tab-indented line, an inline table, a quoted key, a comment) is refused,
  so no grant goes unread.
- **Its files:** Theater keeps a child's filesystem grant inside its spawner's (the daemon's
  root), so actors get `ROOT/actors/`. A manifest granting any other path (the root itself, the
  field's `field/` store and ids, `sup/`, a parent of the root) is refused: actors share this
  daemon with the field's node.

## When the supervisor restarts

Its actors outlive its session (a code change restarts only the supervisor service): the new one
finds them running in its record and watches them again, with no new run. An actor that ended
while it was down (a whole-daemon restart ends them all) runs again from the manifest copy it
kept, with no new fetch: the old run closes with `actor.exited` ("it stopped when the supervisor
restarted"), and the new run's `actor.started` says "resumed" and hangs on it.
The kept copy sits in `sup-state/`, which the daemon's user can write, so before it runs again it
is checked as a fetched manifest is: its sha256 must be the recorded one, and its form, handlers
and grants must pass today's config. Otherwise `actor.refused` says why, and it isn't run.

## Messages

The supervisor takes no command by message: its `on-message` ignores every message (a Wisp actor's
start report included), since any actor in the daemon can message any other. Commands come only
from the field, signed.

## Files

- `supervisor.wisp`: the module.
- `serve-supervisor.wisp`: its service in the daemon.
- `config.example`: the config.
- `test-supervisor`: the test.

field/install-desktop and install-server3 copy them in and write the config when this directory
exists. On server3 the code and config (`sup/`) are root's, read-only to the daemon; its state is
`sup-state/`.

## Test

    supervisor/test-supervisor

It runs a throwaway daemon and node, a local web server for the manifests, and a tiny ticking Wisp
actor. It covers start, chained events, status, stop, restart from the last manifest, a deploy
to v2, an unrequested kill as `actor.exited`, fourteen refusals (a stranger's key, a branch, a foreign
prefix, `..`, a bad name, no manifest, not running, grants of the root, a parent of it and
the field's store, process and runtime handlers, and grants in an inline table or a tab-indented
line), and a lost state that answers nothing twice.
