# CLAUDE.md

This file provides guidance to Claude Code when working with code in this repository.

## Repository Overview

A Claude Code plugin marketplace by [Backchain](https://backchain.ai), published at `backchainai/backchain-plugins`. Skills and manifests are markdown and JSON, and some skills ship executable payload alongside them. `scripts/gates/structure.sh` runs the structural gate, which discovers and runs the tracked stdlib python test suites shipped under a skill's `scripts/` or `evals/` directory and under a top-level `scripts/*/` tooling directory; `claude plugin validate . --strict` runs the lint gate. The `evals/` directories of `advisors` and `diogenes` are `uv` projects with their own `pyproject.toml` and lockfile.

## Plugins

- **advisors** — Decision analysis advisory panel (Team of Rivals)
- **diogenes** — AI-slop content audit (senior-reviewer subagent)
- **scriptorium** — Diataxis-grounded documentation authoring and placement (docs skill)

## Architecture

```
.claude-plugin/marketplace.json    # Marketplace manifest (name: backchain-plugins)
scripts/gates/                     # Structural gate + its self-test (structure.sh, test_structure.sh)
scripts/evals/                     # Trigger-eval harness; costs per run, see its README
docs/decisions/                    # Repo-level decision records
advisors/
  .claude-plugin/plugin.json       # Plugin manifest
  evals/                           # Behavioral eval harness
  skills/
    advisor-*/SKILL.md             # Four individual advisor skills
    advisory-panel/SKILL.md        # Panel orchestration skill
```

### Key patterns

- **Marketplace manifest** (`marketplace.json`) uses relative `source` paths to reference plugins. Each plugin is a self-contained directory.
- **Plugin manifests** (`plugin.json`) declare plugin metadata, discoverability fields, and components.
- **Skills** use YAML frontmatter per the [agentskills.io spec](https://agentskills.io/specification.md). `disable-model-invocation` decides who may invoke a skill. `true` means only the operator can, via `/<skill-name>`; Claude never loads it automatically and never preloads it into a subagent. The default `false` lets Claude invoke it when the description matches the conversation. Set `true` for a skill whose timing the operator controls, as the `advisors` skills do. Leave it `false` for a routing skill that has to fire on its own trigger context. Omitting the field is the same as `false`: `diogenes/skills/audit` omits it deliberately, because its description is written to auto-trigger.

### Adding a new plugin

1. Create a directory at the repo root (e.g., `my-plugin/`)
2. Add `.claude-plugin/plugin.json` with `name`, `description`, `version`, `author`, `license`, `keywords`, `repository`, and `homepage`. Copying an existing manifest is faster and less error-prone than writing the eight fields from scratch. `category` is not one of them: it belongs in the marketplace entry (step 4), and `claude plugin validate` warns when it appears in a `plugin.json`.
3. Add skills under `skills/<skill-name>/SKILL.md`
4. Register the plugin in the root `.claude-plugin/marketplace.json` `plugins` array
5. Update the root `README.md` to list the new plugin. This is a documentation convention that review keeps.

## Verification

Run the gates before opening a pull request:

```
bash scripts/gates/test_structure.sh   # self-test of the structural gate
bash scripts/gates/structure.sh        # structural contracts + tracked python unit suites
claude plugin validate . --strict      # lint gate
```

CI (`.github/workflows/gates.yml`) runs those three, in that order, on every pull request against `main`. Its lint gate uses a pinned CLI (version in `gates.yml`; see `docs/decisions/cli-pin-ownership.md`), so a local CLI of another version can disagree with CI. Everything reports as one status check, `gates`, the one branch protection requires. Run `--strict` locally: plain `validate` exits 0 on warnings that CI fails on.

Stage C runs only `test_*.py` suites under `*/skills/*/scripts/`, `*/skills/*/evals/`, or `scripts/*/`. A suite anywhere else is never discovered and never runs. Stage C runs only staged bytes: an untracked suite, or one with unstaged edits, fails the gate, so `git add` before running it.

Eval commands (behavioral and trigger) are in `CONTRIBUTING.md` under "Pull request checklist".

## GitHub

GitHub Actions is the CI/CD system and GitHub Issues is the issue tracker for this repository.

## Editing guidelines

- When modifying advisor skills, maintain the structured output format section at the bottom of each SKILL.md — advisors are designed to produce consistent, parseable output.
- SKILL.md frontmatter must include `name` (matching directory name) and `description` per the [agentskills.io spec](https://agentskills.io/specification.md).
- Keep SKILL.md files under 500 lines. Move detailed reference material to separate files if needed.
