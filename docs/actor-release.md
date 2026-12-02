# Releasing an actor for the supervisors

A supervisor starts an actor from a **MANIFEST-URL**: the raw URL of the actor's manifest
at a release tag. That manifest's `package` is the wasm attached to the same release, with
`static_package = true`. `templates/actor/` is the kit that makes this so in any repo.

```
https://raw.githubusercontent.com/OWNER/REPO/vX.Y.Z/actor.toml        <- the MANIFEST-URL
  package = "https://github.com/OWNER/REPO/releases/download/vX.Y.Z/NAME.wasm"
```

## Adopting it

1. **Copy** `templates/actor/.github/workflows/release.yml`, `actor.toml` and (to start
   from) `actor.wisp` into the repo, at the same paths from its root.
2. **Fill in** `actor.toml`: `name` (lowercase, digits, `-`), `OWNER/REPO`, and the
   handlers the actor needs. In the workflow's `env`, set `SOURCE` if the source isn't
   `actor.wisp`, and keep `WISP_TAG` at the theater-repl version the supervisors run.
3. **Protect the repo** as sup is (`docs/repo-rules.md`): apply the two rulesets in
   `.github/rulesets/`, and turn on immutable releases.
4. **Release:**
   - In a PR, set `version` and `package` in `actor.toml` to the new version.
   - Merge it, then push the tag (only colinrozzi's tags release):
     `git tag v0.2.0 && git push origin v0.2.0`.
   - The run's summary and the release's notes give the MANIFEST-URL.
5. **Start or upgrade it:** `start NAME MANIFEST-URL`, or `restart NAME MANIFEST-URL`
   with a newer tag's URL. An older tag's URL is a rollback.

## What the workflow checks

It runs on every pull request and every push to main, as a build check with a read-only
token, and releases only on a `v*` tag pushed by `colinrozzi`.

- **The manifest:** `package` is this repo's release asset for the manifest's own
  version, and `static_package` is true. On a tag, the tag is `v` plus that version.
  Otherwise the manifest at the tag would point at some other wasm.
- **The build:** Granite at `WISP_TAG` (built once, then cached) compiles `SOURCE` to
  `NAME.wasm`, and `SHA256SUMS` records its hash.
- **The spawn:** theater-repl at `WISP_TAG` starts the wasm from the manifest, as a
  supervisor would, with the package pointed at a local copy. A wasm whose interface
  metadata that Theater can't read fails here, not on a machine.
- **The release:** a separate job with the write token publishes `NAME.wasm` and
  `SHA256SUMS`. It never builds anything, and never replaces an existing release.
- **The actions it uses** (checkout, cache, upload-artifact, download-artifact) are
  pinned to commit SHAs, with the version in a comment. A moved tag can't run new code
  with the publish job's write token. Update a pin by its SHA, in a reviewed PR.

## Facts this rests on

Found on 2026-12-02 by hale, on a throwaway theater-repl v0.1.49 daemon, ticket 0264:

- **`spawn-actor` takes a manifest URL whose package is also a URL,** and it follows the
  302 redirect that GitHub's release downloads answer with. A relative manifest path
  didn't resolve; a URL is what supervisors use anyway.
- **The template actor spawns with only `self`,** and with no handlers at all. A
  supervisor refuses `runtime` and `process` (sup #8), so ask only for what the actor
  uses.
- **Only typed exports carry interface metadata.** Theater requires it at spawn
  (`__pack_types`). Like `actor.wisp`, use `(export "…" (fn …))` with types. Hand-written
  low-level exports, as in wisp's `examples/actors/hello-actor.wisp`, fail with
  "Unsupported version".
- **`static_package = true` didn't cache in this path:** each `spawn-actor` fetched the
  wasm again. It's still right to set, since the asset never changes, but every start is
  a download.
- **The manifest can't carry the package's sha256 yet:** Theater's manifest has no field
  for it. Immutable releases are what keep the bytes behind a tag's URL fixed.

## Not covered yet

- **Dynamic Wisp programs,** the kind a REPL session runs: they run inside wisp's
  interpreter actor, which starts as an empty session and imports a `wisp-source`
  interface only theater-repl's daemon provides. Releasing one as a single wasm needs a
  wisp change that bakes the program into the interpreter actor. Until then this kit
  releases typed Granite actors.
