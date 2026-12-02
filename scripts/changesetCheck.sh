#!/usr/bin/env bash
set -euo pipefail

# Fails when the PR changes a file that is not on the allowlist and adds no .changeset/*.md entry.
# NO_CHANGESET_PATHS is an extended regex of the paths that need no changeset (docs, CI, tests).
# Every other path needs one, so a new kind of file fails the check until someone allowlists it.
# An added changeset always satisfies the check. Otherwise a dependabot/* branch is handled by
# commit subject: every commit chore(deps-dev) waives the check (a devDependency bump never
# releases), every commit chore(deps) on dependabot/npm_and_yarn gets a patch changeset committed
# to the branch via the Contents API (Dependabot cannot add one), and anything else fails so a
# human decides. A human branch that contains a Dependabot commit still needs a changeset. Needs
# HEAD_REF, PR_NUMBER, PR_TITLE and a GH_TOKEN with contents: write for the auto-created changeset.
# Usage: NO_CHANGESET_PATHS='^(docs/|\.github/)' changesetCheck.sh <base-ref>

base="${1:?usage: changesetCheck.sh <base-ref>}"
no_changeset_paths="${NO_CHANGESET_PATHS:?set NO_CHANGESET_PATHS to a regex of the paths that need no changeset}"

# .changeset/ itself never needs an entry.
needs_entry=$(git diff --name-only "$base...HEAD" | grep -vE '^\.changeset/' | grep -vE "$no_changeset_paths" || true)
entries=$(git diff --name-only --diff-filter=A "$base...HEAD" -- .changeset | grep -E '^\.changeset/.+\.md$' | grep -v '^\.changeset/README\.md$' || true)
# Dependabot-authored subjects on this branch only. Two dots: three dots would also see a
# Dependabot commit that exists only on the base. --no-merges skips GitHub's pull/N/merge commits.
subjects="$(git log "$base..HEAD" --no-merges --format='%an %s' | sed -n 's/^dependabot\[bot\] //p')"

manual_changeset_error() {
  echo "::error::This PR changes files that need a changeset but adds none. Add one with 'changeset add'. If these files never need an entry, add them to NO_CHANGESET_PATHS; for a one-off, add the skip-changeset label."
  echo "Files that need a changeset:"
  echo "$needs_entry"
  exit 1
}

if [[ -z "$needs_entry" ]]; then
  echo "Only allowlisted files changed. No changeset needed."
  exit 0
fi

if [[ -n "$entries" ]]; then
  echo "Changeset found: $entries"
  exit 0
fi

# A human branch that merely contains a Dependabot commit still needs a changeset.
if [[ "${HEAD_REF:-}" == dependabot/* && -n "$subjects" ]]; then
  # devDependency-only bumps (chore(deps-dev):) never release.
  if ! grep -qv '^chore(deps-dev):' <<<"$subjects"; then
    echo "Dependabot devDependency bump. No changeset needed."
    exit 0
  fi

  # Production npm bumps (chore(deps):) release as a patch, so add the changeset Dependabot
  # cannot write and commit it to the pull request branch via the Contents API. Contents-API
  # commits are GitHub-signed and fast-forward only, so branch protection still holds. Only
  # npm/yarn bumps are mapped; a docker or github-actions bump that changes what ships fails
  # and a human decides.
  if [[ "${HEAD_REF}" == dependabot/npm_and_yarn/* ]] && ! grep -qv '^chore(deps):' <<<"$subjects"; then
    pr_number="${PR_NUMBER:?set PR_NUMBER on Dependabot pull requests}"
    changeset_path=".changeset/dependabot-${pr_number}.md"
    printf -- '---\n"%s": patch\n---\n\n%s (#%s)\n' \
      "$(node -p "require('./package.json').name")" "${PR_TITLE:-}" "$pr_number" > "${changeset_path}"
    encoded_path="${changeset_path//\//%2F}"
    put_args=(
      -f message="chore: add patch changeset for Dependabot PR #${pr_number}"
      -f content="$(base64 < "${changeset_path}" | tr -d '\n')"
      -f branch="${HEAD_REF}"
    )
    # The file already exists when a run is re-executed.
    if file_sha="$(gh api "repos/${GITHUB_REPOSITORY}/contents/${encoded_path}" --method GET -f ref="${HEAD_REF}" --jq '.sha' 2>/dev/null)"; then
      put_args+=(-f sha="${file_sha}")
    fi
    gh api -X PUT "repos/${GITHUB_REPOSITORY}/contents/${encoded_path}" "${put_args[@]}"
    echo "Created ${changeset_path} on ${HEAD_REF}"
    exit 0
  fi
fi

manual_changeset_error
