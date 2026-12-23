#!/usr/bin/env bash
# Tracked structural + unit-test gate for backchain-plugins.
#
# This is a content-only repository (markdown + JSON) plus a handful of
# stdlib-only python test suites shipped alongside skill scripts. This gate
# asserts:
#   Stage A -- SKILL.md frontmatter contracts (name matches directory,
#              description present, file <= 500 lines).
#   Stage B -- every tracked *.json file is valid JSON.
#   Stage C -- every tracked test_*.py suite under a skills/*/scripts/ or
#              skills/*/evals/ directory (any plugin, not just
#              scriptorium) or directly under a top-level scripts/*/
#              tooling directory (e.g. scripts/evals/) is discovered and
#              run via `python3 -m unittest`; an untracked match is
#              reported and refused.
#   Stage D -- every tracked scripts/gates/test_*.sh self-test is run,
#              recursion-guarded by GATE_SELFTEST (see below); an untracked
#              match is reported and refused.
#   Stage E -- .claude-plugin/marketplace.json entries resolve: each
#              entry's source directory exists and contains a
#              .claude-plugin/plugin.json whose name matches the entry
#              name. Listing a plugin in the root README.md is a
#              documentation convention kept by review; CLAUDE.md records
#              it.
#
# Exit-code table:
#   0 = all contracts hold and all suites pass
#   1 = a contract violation, a failing python suite, or a failing self-test
#   2 = cannot run (no git root, jq missing, python3 missing while suites exist)
#
# Recursion guard: when GATE_SELFTEST is set to a non-empty value, Stage D is
# skipped entirely. scripts/gates/test_structure.sh exports GATE_SELFTEST=1
# before invoking any copy of this gate, so the gate never re-enters its own
# self-test while being self-tested. Stage D itself also exports
# GATE_SELFTEST=1 for every self-test it invokes, so the guard is
# depth-independent rather than relying on each future self-test author
# remembering to export it.
#
# Discovery rule: a stage that EXECUTES a discovered file (Stage C, Stage D)
# selects PATHS from `git ls-files --cached` (the git index), then refuses,
# before executing anything, every collected path whose bytes the index does
# not pin -- `python3 -m unittest` and `bash` open working-tree content,
# not the indexed blob, so index membership of a path alone says nothing
# about the content executed. Two refusals close that gap (refuse_unsafe
# below): a path whose index entry is a symlink (mode 120000) or a gitlink
# (mode 160000), whose bytes come from a target the index does not track at
# that path; and a path whose working-tree content differs from its indexed
# blob, a path missing from the working tree included. What this buys: a
# file that executes is staged, at that path, with the bytes that run. An
# untracked file can never introduce a NEW executed path, since a path
# absent from the index never appears in `--cached` output, and unstaged
# edits to an already-tracked path no longer execute either -- they fail the
# gate, naming the path, so the edits must be staged to run. A refused path
# is skipped rather than aborting its stage: the other collected paths still
# run, and every refusal is reported. A stage that only reads a discovered
# file (A, B) keeps `--others --exclude-standard` in its discovery, so an
# untracked, non-ignored file still gets validated (see the Stage E comment
# below: `--exclude-standard` means a gitignored manifest escapes Stage B,
# which is why Stage E re-validates the marketplace manifest directly).
#
# Rationale, do not re-widen: this gate runs inside a contributor's or
# coding agent's edit-and-test loop, where files can be written into a
# worktree before any human reads the diff. With --others on an executing
# glob, a file appearing in the tree is enough to get it run: no staging, no
# entry in the diff a reviewer will ever open. Narrowing to --cached does not
# mean a human has approved the file: `git add` is one command, available to
# whoever or whatever wrote the file (the refusal message below says so
# verbatim, "stage it with 'git add' to run it"). What the control actually
# buys is narrower: execution now implies the file is staged, and staging is
# what puts a file in the diff a reviewer reads, not review itself. That is
# still the hole worth closing -- an unstaged file executing without ever
# entering that diff -- so forcing the file into staged state before it runs
# is the point; it just is not a proxy for a human having looked at it.
# Untracked matches are reported rather than skipped, so an unstaged suite
# fails loudly instead of silently not running. The content refusals above
# carry the same rule from paths to bytes: unstaged edits to an
# already-tracked suite do not execute either, so the content that runs is
# the content staged into the diff a reviewer reads.
set -uo pipefail

root=$(git rev-parse --show-toplevel 2>/dev/null) || exit 2
cd "$root" || exit 2
command -v jq >/dev/null 2>&1 || { echo "ERROR  jq not found"; exit 2; }

fail=0

# refuse_untracked <label> <newline-separated paths> -- reports each path as
# an untracked-and-refused FAIL. Modeled on efail (Stage E, below): not
# `local` -- bash resolves the unqualified `fail=1` dynamically, so it must
# land on this file's top-level `fail`, not a shadow.
refuse_untracked() {
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    echo "FAIL  untracked $1, refusing to execute (stage it with 'git add' to run it): $f"
    fail=1
  done <<< "$2"
}

# refuse_unsafe <label> <newline-separated collected paths> -- partitions
# paths collected from the index into the ones whose executed bytes the
# index pins (left in `safe`, one per line, for the caller to run) and the
# ones refused. Two refusals, both contract violations (fail=1):
#   1. the index entry is not a regular file -- mode 120000 (symlink) or
#      160000 (gitlink) -- so the bytes executed come from a target the
#      index does not track at that path;
#   2. the working-tree content differs from the indexed blob, a path
#      missing from the working tree included. `git diff --name-only`
#      (index vs working tree) decides this rather than a hand-rolled hash
#      comparison, so git's own content filters apply and an entry that is
#      merely stat-dirty -- same bytes, new mtime -- is not reported as
#      drift.
# One `git` call builds each list; membership is tested with `grep -qxF`, so
# a path holding regex metacharacters or spaces compares literally. Message
# shape follows refuse_untracked above -- same FAIL prefix, same "refusing
# to execute (<remedy>)" clause, offending path last on the same line --
# because the self-tests grep the refusal text and the path together.
# Not `local` on `safe`, for the reason refuse_untracked gives about `fail`:
# bash resolves the unqualified assignment dynamically, so it must land on
# this file's top-level variable.
refuse_unsafe() {
  local label="$1"
  local f mode symlinked="" drifted=""
  local -a collected=()
  safe=""
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    collected+=("$f")
  done <<< "$2"
  [ "${#collected[@]}" -gt 0 ] || return 0
  # `--stage -z` records are "<mode> <sha> <stage>\t<path>"; cutting at the
  # FIRST tab keeps a path that itself contains one intact.
  while IFS= read -r -d '' f; do
    mode=${f%% *}
    case "$mode" in
      120000|160000) symlinked="$symlinked${f#*$'\t'}"$'\n' ;;
    esac
  done < <(git ls-files --stage -z -- "${collected[@]}")
  while IFS= read -r -d '' f; do
    drifted="$drifted$f"$'\n'
  done < <(git diff -z --name-only -- "${collected[@]}")
  for f in "${collected[@]}"; do
    if printf '%s' "$symlinked" | grep -qxF -- "$f"; then
      echo "FAIL  symlinked $label, refusing to execute (only a regular file staged at that path can run): $f"
      fail=1
    elif printf '%s' "$drifted" | grep -qxF -- "$f"; then
      echo "FAIL  unstaged edits to $label, refusing to execute (stage them with 'git add' to run it): $f"
      fail=1
    else
      safe="$safe$f"$'\n'
    fi
  done
}

# Stage A -- SKILL.md frontmatter contracts.
while IFS= read -r f; do
  [ -n "$f" ] || continue
  dir=$(basename "$(dirname "$f")")
  name=$(awk '/^---$/{c++; next} c==1 && /^name:/{sub(/^name:[[:space:]]*/,""); print; exit}' "$f")
  [ "$name" = "$dir" ] || {
    echo "FAIL  frontmatter name '$name' does not match directory '$dir': $f"
    fail=1
  }
  awk '/^---$/{c++; next} c==1 && /^description:/{found=1} END{if (found==0) exit 1}' "$f" || {
    echo "FAIL  frontmatter missing description: $f"
    fail=1
  }
  lines=$(wc -l < "$f" | tr -d ' ')
  [ "$lines" -le 500 ] || {
    echo "FAIL  SKILL.md exceeds 500 lines ($lines): $f"
    fail=1
  }
done < <(git ls-files --cached --others --exclude-standard '*SKILL.md')

# Stage B -- JSON validity.
while IFS= read -r j; do
  [ -n "$j" ] || continue
  jq empty "$j" >/dev/null 2>&1 || {
    echo "FAIL  invalid JSON: $j"
    fail=1
  }
done < <(git ls-files --cached --others --exclude-standard '*.json')

# Stage C -- python unit suites. Generalized past scriptorium/ on purpose so
# a future plugin's suites cannot silently go uncollected. Discovery rule:
# see the header's `Discovery rule:` paragraph. Breadth note: git pathspec
# globs are not path-separator-aware, so this glob also matches a tracked
# .py file nested under a scripts/test_*/ subtree (e.g.
# plug/skills/demo/scripts/test_sub/helper.py), not only a test_*.py file
# directly in scripts/. The second glob, scripts/*/test_*.py, collects
# repo-level tooling suites (e.g. scripts/evals/test_run_trigger_evals.py)
# that sit beside scripts/gates/ rather than under any one plugin's skill.
# The third glob, */skills/*/evals/test_*.py, reaches a skill's own evals/
# directory, which is where the per-skill eval convention puts its suites.
py_tracked=$(git ls-files --cached '*/skills/*/scripts/test_*.py' '*/skills/*/evals/test_*.py' 'scripts/*/test_*.py')
py_untracked=$(git ls-files --others --exclude-standard '*/skills/*/scripts/test_*.py' '*/skills/*/evals/test_*.py' 'scripts/*/test_*.py')

refuse_untracked "python suite" "$py_untracked"

if [ -n "$py_tracked" ]; then
  command -v python3 >/dev/null 2>&1 || { echo "ERROR  python3 not found"; exit 2; }
  refuse_unsafe "python suite" "$py_tracked"
  py_safe="$safe"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    dir=$(dirname "$f")
    mod=$(basename "$f" .py)
    py_out=$(mktemp "${TMPDIR:-/tmp}/gate-py.XXXXXX")
    if ( cd "$dir" && PYTHONDONTWRITEBYTECODE=1 python3 -m unittest "$mod" ) >"$py_out" 2>&1; then
      echo "PASS  python suite: $f"
      tail -n 3 "$py_out"
    else
      echo "FAIL  python suite: $f"
      cat "$py_out"
      fail=1
    fi
    rm -f "$py_out"
  done <<< "$py_safe"
elif [ -z "$py_untracked" ]; then
  echo "NOTE  no python test suites found, skipping Stage C"
fi

# Stage D -- gate self-tests. Skipped when GATE_SELFTEST is set (see the
# header's `Recursion guard:` paragraph). scripts/gates/test_structure.sh
# sets it. Discovery rule: see the header's `Discovery rule:` paragraph.
if [ -n "${GATE_SELFTEST:-}" ]; then
  echo "NOTE  GATE_SELFTEST set, skipping Stage D self-tests"
else
  # Breadth note: git pathspec globs are not path-separator-aware, so this
  # glob also matches a tracked .sh file nested under a scripts/gates/
  # test_*/ subtree (e.g. scripts/gates/test_sub/helper.sh), not only a
  # file directly in scripts/gates/.
  st_tracked=$(git ls-files --cached 'scripts/gates/test_*.sh')
  st_untracked=$(git ls-files --others --exclude-standard 'scripts/gates/test_*.sh')

  refuse_untracked "gate self-test" "$st_untracked"

  if [ -n "$st_tracked" ]; then
    refuse_unsafe "gate self-test" "$st_tracked"
    st_safe="$safe"
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      st_out=$(mktemp "${TMPDIR:-/tmp}/gate-st.XXXXXX")
      if GATE_SELFTEST=1 bash "$f" >"$st_out" 2>&1; then
        :
      else
        echo "FAIL  self-test: $f"
        cat "$st_out"
        fail=1
      fi
      rm -f "$st_out"
    done <<< "$st_safe"
  fi
fi

# Stage E -- marketplace entry resolution.
mp="$root/.claude-plugin/marketplace.json"
if [ ! -f "$mp" ]; then
  echo "NOTE  no marketplace manifest found, skipping Stage E"
else
  # Stage B already jq-validates every tracked *.json file, including this
  # manifest, so a corrupt manifest emits a FAIL there too. Re-validating
  # here is deliberate: Stage B discovers via `git ls-files --cached
  # --others --exclude-standard` (so a gitignored manifest escapes it) and
  # only sets a flag, whereas Stage E needs a local decision about whether
  # to attempt resolution at all.
  if ! jq empty "$mp" >/dev/null 2>&1; then
    # Exception: this branch sits outside the `else` below where e_fail is
    # initialized, so it sets fail=1 only, not e_fail.
    echo "FAIL  invalid JSON, cannot resolve marketplace entries: $mp"
    fail=1
  else
    e_fail=0
    n=0
    # efail: Stage E's failure sink. Not `local` -- bash resolves unqualified
    # assignments dynamically, so this must land on the enclosing fail/e_fail
    # rather than shadow them.
    efail() { echo "FAIL  $*"; fail=1; e_fail=1; }
    # A manifest that exists but resolves to zero plugin entries (missing
    # "plugins" key or an empty array) is a structural defect, not a clean
    # skip -- distinct from case_no_marketplace, where the manifest file
    # itself is absent. `length` succeeds on objects, strings, and numbers,
    # not just arrays, so plugins_count coming back empty only catches a
    # narrow class of malformed shapes (e.g. `null` or a boolean). The
    # general case -- a `.plugins` shape that `length` can measure but
    # `.plugins[]` cannot iterate, or a single bad entry that aborts the
    # loop partway through and silently drops the remaining entries -- is
    # caught below by comparing plugins_count against the number of entries
    # the loop actually read.
    plugins_count=$(jq -r '(.plugins // []) | length' "$mp" 2>/dev/null)
    if [ -z "$plugins_count" ]; then
      efail "marketplace manifest plugins field could not be resolved: $mp"
    elif [ "$plugins_count" -eq 0 ]; then
      efail "marketplace manifest has no plugin entries: $mp"
    else
      # Delimit with \u001f (unit separator) rather than a tab: tab
      # is an IFS-whitespace character, so `IFS=$'\t' read` still trims a
      # leading empty field (an entry with a missing/empty name) instead of
      # preserving it, silently misattributing the source value to $name.
      # \u001f is not IFS whitespace, so empty fields are preserved.
      while IFS=$'\x1f' read -r name source; do
        n=$((n + 1))
        if [ -z "$name" ]; then
          efail "marketplace entry #$n has no name: $mp"
          continue
        fi
        if [ -z "$source" ]; then
          efail "marketplace entry '$name' has no source: $mp"
          continue
        fi
        src_dir="$root/${source#./}"
        if [ ! -d "$src_dir" ]; then
          efail "marketplace entry '$name' source directory does not exist: $source"
          continue
        fi
        plugin_manifest="$src_dir/.claude-plugin/plugin.json"
        if [ ! -f "$plugin_manifest" ]; then
          efail "marketplace entry '$name' missing plugin manifest: $source/.claude-plugin/plugin.json"
          continue
        fi
        # Use jq's `empty` (no output), not a "null" string sentinel: a
        # manifest with no .name and an entry literally named "null" would
        # otherwise both resolve to the string "null" and compare equal.
        plugin_name=$(jq -r '.name // empty' "$plugin_manifest" 2>/dev/null)
        if [ -z "$plugin_name" ]; then
          efail "marketplace entry '$name' plugin manifest has no name: $plugin_manifest"
        elif [ "$plugin_name" != "$name" ]; then
          efail "marketplace entry '$name' does not match plugin manifest name '$plugin_name': $plugin_manifest"
        fi
      done < <(jq -r '.plugins[] | ((.name // "")) + "\u001f" + ((.source // ""))' "$mp" 2>/dev/null)
      if [ "$n" -ne "$plugins_count" ]; then
        efail "marketplace manifest declares $plugins_count plugin entries but only $n could be read: $mp"
      fi
    fi
    [ "$e_fail" -eq 0 ] && echo "PASS  marketplace entries resolve ($n plugins)"
  fi
fi

[ "$fail" -eq 0 ] && echo "PASS  structural contracts hold"
exit $fail
