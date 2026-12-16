#!/usr/bin/env bash
# Test for drop-upstream-workflows.sh: upstream workflow files that return through
# a rebase (modified or new) are removed, locke-* workflows stay.
set -euo pipefail

SCRIPT="$(cd "$(dirname "$0")" && pwd)/drop-upstream-workflows.sh"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
cd "$T"
git init -q -b main .
git config user.name test
git config user.email test@example.com
mkdir -p .github/workflows

echo a > .github/workflows/ci.yml
echo a > .github/workflows/locke-pr.yml
echo a > app.txt
git add -A && git commit -q -m base
git tag base

# Locke side: deletes the upstream workflow, edits its own, patches app.txt.
git checkout -q -b locke
git rm -q .github/workflows/ci.yml
echo b > .github/workflows/locke-pr.yml
echo locke > app.txt
git commit -q -am locke

# Upstream side: modifies the deleted workflow and adds a new one.
git checkout -q -b upstream base
echo upstream > .github/workflows/ci.yml
echo new > .github/workflows/new.yml
git add -A && git commit -q -m upstream
git tag release

git checkout -q locke
if git rebase release >/dev/null 2>&1; then
  echo "FAIL: expected a modify/delete conflict"; exit 1
fi
[ "$(git diff --name-only --diff-filter=U)" = ".github/workflows/ci.yml" ] \
  || { echo "FAIL: unexpected conflict set"; exit 1; }

bash "$SCRIPT" >/dev/null
[ -z "$(git diff --name-only --diff-filter=U)" ] || { echo "FAIL: conflict left"; exit 1; }
GIT_EDITOR=true git rebase --continue >/dev/null 2>&1

bash "$SCRIPT" >/dev/null
[ "$(ls .github/workflows)" = "locke-pr.yml" ] || { echo "FAIL: workflows left: $(ls .github/workflows)"; exit 1; }
[ "$(cat .github/workflows/locke-pr.yml)" = "b" ] || { echo "FAIL: locke workflow changed"; exit 1; }
[ -z "$(git ls-files .github/workflows | grep -v locke-)" ] || { echo "FAIL: tracked upstream workflow"; exit 1; }

echo "ok"
