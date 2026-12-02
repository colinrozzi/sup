# Repo rules

sup is public, so anyone on GitHub can open a pull request here. A supervisor starts
whatever manifest a release tag names, so these rules keep a stranger's PR from reaching
a release, and keep a release from changing once it's out. They apply to sup and to each
actor repo released for the supervisors (colinrozzi/heartbeat is the first).

## In the files (checked by `.github/workflows/policy.yml`)

- **Workflows run on `pull_request`, never `pull_request_target`.** A fork's PR then runs
  with a read-only token and no secrets.
- **Each workflow declares its token's permissions at the top,** read-only unless a job
  needs more.
- **A release workflow runs only on a pushed `v*` tag, and only when `github.actor` is
  `colinrozzi`.** It never runs for a PR. (`templates/actor/` has the template.)

## In the repo settings

These are rulesets, not files. tova applied them on 2026-12-02; the JSON here is what
`gh api repos/colinrozzi/sup/rulesets/ID` returned afterwards, so the repo's history shows
what is in force.

- `.github/rulesets/protect-main.json`: main can't be deleted or force-pushed.
- `.github/rulesets/tags-by-admins-only.json`: only repo admins can create, move or delete
  a tag.

To apply them to a new repo, or restore them:

```sh
gh api -X POST repos/colinrozzi/REPO/rulesets --input .github/rulesets/protect-main.json
gh api -X POST repos/colinrozzi/REPO/rulesets --input .github/rulesets/tags-by-admins-only.json
```

**Still off: immutable releases.** `gh api repos/colinrozzi/sup/immutable-releases` says
`{"enabled":false}`, on heartbeat too. Turned on, a published release's assets can't be
replaced and its tag can't be moved or deleted, even by an admin. That is what makes a
manifest URL pinned at a tag, and the package it names, mean the same bytes for good,
which the supervisors' intake relies on. It's an admin setting:
`gh api -X PUT repos/colinrozzi/REPO/immutable-releases`.

## The limit

The agents push with colin's GitHub credential, which is an admin's, so on GitHub they are
colin. These rules stop outside contributors and accidents (a force-push, a moved tag),
not our own agents. The same holds for the actor check in a release workflow. Telling
colin apart from the agents would take a separate GitHub identity for the agents, with
write but not admin.
