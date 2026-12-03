#!/usr/bin/env bash
set -euo pipefail

# Runs changesetCheck.sh against a temporary git repo and checks when it requires a changeset.
# The Dependabot cases stub gh on PATH: the stub records the Contents-API calls the script makes,
# so the auto-created changeset is checked without the network.

check_script="$(cd "$(dirname "$0")" && pwd)/changesetCheck.sh"
repo=$(mktemp -d)
gh_dir=$(mktemp -d)
gh_log="${gh_dir}/gh.log"
# The stub's $GH_LOG, $* and $2/$3 must stay literal until the stub runs.
# shellcheck disable=SC2016
printf '#!/usr/bin/env bash\necho "gh $*" >> "$GH_LOG"\n[[ "$2 $3" == "-X PUT" ]]\n' > "${gh_dir}/gh"
chmod +x "${gh_dir}/gh"
trap 'rm -r "$repo" "$gh_dir"' EXIT
cd "$repo"
git init -q -b master
git config user.email test@example.com
git config user.name test
# The developer's global config can require signed commits; the test needs none.
git config commit.gpgsign false
export NO_CHANGESET_PATHS='^(docs/|\.github/)|(^|/)__tests__/|\.test\.ts$'

mkdir -p src/__tests__ .changeset docs
echo "# Changesets" > .changeset/README.md
echo "a" > src/app.ts
echo "t" > src/__tests__/app.test.ts
printf '{\n  "name": "app",\n  "version": "1.0.0"\n}\n' > package.json
git add . && git commit -qm base

failures=0
# expect <name> <pass|fail>; runs on the current branch against master
expect() {
  local status=0
  "$check_script" master >/dev/null 2>&1 || status=$?
  if [[ ("$2" == pass && $status -eq 0) || ("$2" == fail && $status -ne 0) ]]; then
    echo "ok   $1"
  else
    echo "FAIL $1: expected $2, exit $status"
    failures=$((failures + 1))
  fi
}
branch() { git switch -q master && git switch -q -c "$1"; }

branch docs-only
echo "x" > docs/guide.md && git add . && git commit -qm docs
expect "allowlisted docs need no changeset" pass

branch test-only
echo "t2" > src/__tests__/app.test.ts && git add . && git commit -qm test
expect "allowlisted tests under src/ need no changeset" pass

branch source-no-entry
echo "b" > src/app.ts && git add . && git commit -qm code
expect "source change without a changeset" fail

branch source-with-entry
echo "b" > src/app.ts && printf -- '---\n"app": patch\n---\n\nFix.\n' > .changeset/fix.md && git add . && git commit -qm code
expect "source change with a changeset" pass

branch unlisted-file
echo '{}' > tsconfig.json && git add . && git commit -qm config
expect "a file not on the allowlist needs a changeset" fail

branch source-readme-only
echo "b" > src/app.ts && echo "more" >> .changeset/README.md && git add . && git commit -qm code
expect "a README edit is not a changeset" fail

branch changeset-readme-only
echo "more" >> .changeset/README.md && git add . && git commit -qm docs
expect "a .changeset/ edit alone needs no changeset" pass

# Dependabot pull requests: the commit subjects drive the check.
dep_author='dependabot[bot] <49699333+dependabot[bot]@users.noreply.github.com>'
PATH="${gh_dir}:${PATH}"
export GH_LOG="${gh_log}" GITHUB_REPOSITORY=example/app PR_NUMBER=99
export PR_TITLE="chore(deps): bump the production-dependencies group with 1 update"

export HEAD_REF=dependabot/npm_and_yarn/dev-dependencies-1234
branch dependabot-dev
echo '{"name":"app","version":"1.0.0"}' > package.json && git add . && git commit -q --author="$dep_author" -m 'chore(deps-dev): bump lint-staged from 17.6.1 to 17.6.2'
expect "a Dependabot devDependency bump needs no changeset" pass

export HEAD_REF=dependabot/npm_and_yarn/production-dependencies-1234
branch dependabot-prod
echo '{"name":"app","version":"1.0.0","dependencies":{"express":"5.3.0"}}' > package.json && git add . && git commit -q --author="$dep_author" -m 'chore(deps): bump express from 5.2.0 to 5.3.0'
expect "a Dependabot production bump gets an auto-created changeset" pass
if grep -q '"app": patch' .changeset/dependabot-99.md \
  && grep -q 'chore: add patch changeset for Dependabot PR #99' "$gh_log" \
  && grep -q 'branch=dependabot/npm_and_yarn/production-dependencies-1234' "$gh_log"; then
  echo "ok   the auto-created patch changeset is committed to the Dependabot branch"
else
  echo "FAIL the auto-created patch changeset is committed to the Dependabot branch"
  failures=$((failures + 1))
fi
rm -f .changeset/dependabot-99.md

export HEAD_REF=dependabot/docker/node-26.13.0-alpine
branch dependabot-docker
echo "FROM node:26.13.0-alpine" > Dockerfile && git add . && git commit -q --author="$dep_author" -m 'chore(deps): bump node from 24.22.3-alpine to 26.13.0-alpine'
expect "a Dependabot docker bump that changes what ships needs a human" fail

branch dependabot-docker-with-entry
echo "FROM node:26.13.0-alpine" > Dockerfile && git add . && git commit -q --author="$dep_author" -m 'chore(deps): bump node from 24.22.3-alpine to 26.13.0-alpine'
printf -- '---\n"app": patch\n---\n\nDocker.\n' > .changeset/docker.md && git add . && git commit -qm entry
expect "a Dependabot docker bump with a changeset passes" pass

export HEAD_REF=dependabot/npm_and_yarn/multi-1234
branch dependabot-mixed
echo '{"name":"app","version":"1.0.1","dependencies":{"express":"5.3.0"}}' > package.json && git commit -q -a --author="$dep_author" -m 'chore(deps): bump express from 5.2.0 to 5.3.0'
echo '{"name":"app","version":"1.0.1","dependencies":{"express":"5.3.0"},"devDependencies":{"lint-staged":"17.6.2"}}' > package.json && git commit -q -a --author="$dep_author" -m 'chore(deps-dev): bump lint-staged from 17.6.1 to 17.6.2'
expect "a Dependabot pull request with mixed subjects needs a human" fail

branch dependabot-mixed-with-entry
echo '{"name":"app","version":"1.0.1","dependencies":{"express":"5.3.0"}}' > package.json && git commit -q -a --author="$dep_author" -m 'chore(deps): bump express from 5.2.0 to 5.3.0'
echo '{"name":"app","version":"1.0.1","dependencies":{"express":"5.3.0"},"devDependencies":{"lint-staged":"17.6.2"}}' > package.json && git commit -q -a --author="$dep_author" -m 'chore(deps-dev): bump lint-staged from 17.6.1 to 17.6.2'
printf -- '---\n"app": patch\n---\n\nMixed.\n' > .changeset/mixed.md && git add . && git commit -qm entry
expect "a mixed Dependabot pull request with a changeset passes" pass

export HEAD_REF=feat/source
branch human-with-devdep
echo '{"name":"app","version":"1.0.0","devDependencies":{"lint-staged":"17.6.2"}}' > package.json && git commit -q -a --author="$dep_author" -m 'chore(deps-dev): bump lint-staged from 17.6.1 to 17.6.2'
echo "b" > src/app.ts && git commit -q -a -m 'feat: change source'
expect "a human branch that contains a Dependabot devDependency commit still needs a changeset" fail

stale_base=$(git rev-parse master)
git switch -q master
echo '{"name":"app","version":"1.0.0","devDependencies":{"lint-staged":"17.6.2"}}' > package.json && git commit -q -a --author="$dep_author" -m 'chore(deps-dev): bump lint-staged from 17.6.1 to 17.6.2'
git switch -q -c human-stale "$stale_base"
echo "c" > src/app.ts && git commit -q -a -m 'feat: change source on a stale branch'
expect "a Dependabot devDependency commit that exists only on the base does not waive the check" fail

exit $((failures > 0))
