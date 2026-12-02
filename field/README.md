# The supervisors' field (sup 0261)

A small field of its own for running actors on our machines (doc/supervisors, parts 1-2).
Its own rules and ids, a node on the desktop and one on server3, peered only with each other;
the chat-and-work field is untouched.

- **The desktop:** its own theater-repl daemon on 127.0.0.1:7791 (systemd --user unit
  `sup-field`), root `~/work/sup-field/root`, keys `~/.local/share/sup-field/keys`. Its node is
  127.0.0.1:7820; its peer pulls both ways through server3's gate.
- **server3:** its own daemon as the theater user, control port 127.0.0.1:7792 (system unit
  `sup-field`), root `/var/lib/sup-field/root`. Its node is 127.0.0.1:7820 and its gate
  0.0.0.0:7444 (TLS with the new.colinrozzi.com certificate, then a challenge from a key in
  `field/gate-keys`: only `sup.desktop`).
- **Rules** (`rules.in`, made into each node's `field/rules` by `render-rules`):
  - `id/`: only `sup.desktop` registers ids, and every registered name is protected (only
    `sup.desktop` adds or retires its keys).
  - `sup/`: any registered id (`sup/ id`). The ids are only the `commanders` and the
    supervisors, and each supervisor checks its own commanders list (0262).
  - `actors/<machine>/`: only that machine's supervisor key.
- **First ids:** the `commanders` file (colin, tova, remy, with the keys they already sign
  with) and `sup.<machine>` for each line of `supervisors`.

## Installing

1. `field/install-desktop`. It prints `desktop <key>`: add it to `supervisors` and commit.
2. `field/install-server3`, as root over ssh, so a pinned run for colin's phone. It prints
   `server3 <key>`: add it to `supervisors` and commit.
3. `field/install-desktop` again (registers `sup.server3` and puts `actors/server3/` in the
   desktop's rules), then `field/install-server3` again (the same rules on server3).

Both installs are idempotent: run them again after the rules or the field code change.

## Posting

There is no node-chat here, by design. A tool signs an event itself with the key of its `from`
name and sends `admit SIG LEN` plus the event (field/SPEC-node 2) to 127.0.0.1:7820.

## Test

`field/test-field [FIELD]` runs install-desktop on a throwaway daemon, then checks what the rules
admit and refuse.
