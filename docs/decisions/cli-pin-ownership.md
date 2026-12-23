---
title: The CI Claude Code CLI Pin Stays Unowned
prepared_by: Claude Code
updated: 2026-09-06T00:20:00+00:00
purpose: Record why the exact `@anthropic-ai/claude-code` pin in the gates workflow has no owner, no cadence, and no dependency bot, and what would change that.
tags: []
aliases: []
---

# The CI Claude Code CLI Pin Stays Unowned

## Decision

The lint gate's CLI pin in `.github/workflows/gates.yml` —
`npm install -g @anthropic-ai/claude-code@2.1.261` — is left **unowned**: no
scheduled bump, no dependency bot, no rotation, nobody named. It moves when the
required `gates` check goes red, or when the repository wants validation
behavior only a newer CLI has, in a pull request that shows the new version
passing. Decided by @ckrough on 2026-09-05.

This is a decision not to add a mechanism. It is written down because an
unowned pin reads as an oversight, and the two obvious corrections — wiring up
a dependency bot, or bumping on a calendar — each add standing work the
repository has not chosen to carry.

## Context

The workflow's install step already carries the reasoning for pinning at all:
an unpinned install lets an upstream release turn a required check red with no
change in this repository. The pin is exact, not a range, so every run installs
the same version. It is a separate step from the lint gate itself so that an
install failure reads as a red "Install Claude Code CLI" and a validation
failure reads as a red "Lint gate".

What the workflow does not say is who watches the pin. This record answers
that: nobody, on purpose.

## Reasoning

**An exact pin cannot drift.** The version only changes when someone edits the
file, so the class of failure that motivates dependency automation elsewhere —
an upstream release arriving unasked — cannot happen here.

**The two remaining failure modes are loud already.** The pinned version could
be unpublished or yanked from the registry, and the runner image could move in
a way that breaks the package's `engines.node >= 22.0.0` requirement. Both
surface on the next pull request as a red required check at a step named for
the cause, and the workflow's "Verify runner prerequisites" step asserts
`node`, `npm`, `python3`, and `jq` up front so a runner-image regression fails
with an obvious message rather than an opaque error mid-gate. A red required
check also cannot reach the default branch.

**A watcher would only reproduce a signal that already arrives.** A bot,
a cron, or a named owner checking periodically would add recurring work whose
entire output is the notification the required check delivers for free, on the
first pull request that would have been affected.

## Consequences

- The pinned CLI may fall arbitrarily far behind the current release. Accepted:
  the gate's job is to validate this repository's manifests, not to exercise
  the newest CLI.
- Nobody is on the hook for watching the registry. The first red `gates` run is
  the notification.
- When a bump is needed, it happens the way the workflow comment already
  describes — deliberately, in a pull request that demonstrates the new CLI
  still passes `claude plugin validate . --strict`, with the version edited in
  exactly one place.

## Revisit conditions

- The `gates` check goes red at the CLI install step, or at the lint step in a
  way traceable to the CLI version.
- The repository wants validation behavior that only a newer CLI provides.
- The lint gate stops being the only consumer of the pin — a second workflow
  or a local script depending on the same version makes one unowned constant
  in two places a different problem.
