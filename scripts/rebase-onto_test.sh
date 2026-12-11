#!/usr/bin/env bash
# End-to-end test for rebase-onto.sh: a rebase whose only conflict is an upstream
# change to a workflow file Locke deleted finishes without a conflict exit, and no
# upstream workflow file is left. The build steps run against a stub wrapper.
# Also exercise the daily workflow's rebase step against the same upstream.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
cd "$T"

git init -q -b main upstream
cd upstream
git config user.name test
git config user.email test@example.com
mkdir -p .github/workflows scripts model/redis
echo a > .github/workflows/ci.yml
echo a > .github/workflows/locke-pr.yml
cp "$HERE/rebase-onto.sh" "$HERE/drop-upstream-workflows.sh" scripts/
printf '#!/usr/bin/env bash\nexit 0\n' > mvnw
chmod +x mvnw
echo base > app.txt
echo base > cache.txt
git add -A && git commit -q -m base
cd ..

git clone -q upstream work
cd work
git config user.name test
git config user.email test@example.com
mkdir -p model/redis
printf '<project><parent><version>1.0.0</version></parent></project>\n' > model/redis/pom.xml
git mv cache.txt model/redis/cache.txt
git add -A && git commit -q -m "redis module"
git rm -q .github/workflows/ci.yml
echo locke > app.txt
git commit -q -am "locke patch"

cd ../upstream
echo upstream > .github/workflows/ci.yml
echo new > .github/workflows/new.yml
git add -A && git commit -q -m "upstream release"
git tag 99.0.0
cd ../work

status=0
out="$(bash scripts/rebase-onto.sh 99.0.0 main 2>&1)" || status=$?
[ "$status" = 0 ] || { echo "$out"; echo "FAIL: script exited $status"; exit 1; }
echo "$out" | grep -q '::SUCCESS::' || { echo "$out"; echo "FAIL: no success line"; exit 1; }
[ "$(git ls-files .github/workflows)" = ".github/workflows/locke-pr.yml" ] \
  || { echo "FAIL: workflows left: $(git ls-files .github/workflows)"; exit 1; }
grep -q '<version>99.0.0</version>' model/redis/pom.xml || { echo "FAIL: pom not bumped"; exit 1; }
[ "$(cat app.txt)" = "locke" ] || { echo "FAIL: patch lost"; exit 1; }

WORKFLOW="$HERE/../.github/workflows/locke-rebase-test.yml"
CARE_RE="$(sed -n "s/^          CARE_RE: '\(.*\)'$/\1/p" "$WORKFLOW")"
export CARE_RE
export RUNNER_TEMP="$T"
export GITHUB_OUTPUT="$T/output"
awk '
  /^        id: rebase$/ { step = 1 }
  step && /^      - name:/ { exit }
  step && run { sub(/^          /, ""); print }
  step && /^        run: \|$/ { run = 1 }
' "$WORKFLOW" > "$T/rebase-check.sh"
awk '
  /^      - name: Add upstream$/ { step = 1 }
  step && run { sub(/^          /, ""); print }
  step && /^        run: \|$/ { run = 1 }
  step && run && /^$/ { exit }
' "$WORKFLOW" | sed "s#https://github.com/keycloak/keycloak.git#../upstream#g" > "$T/add-upstream.sh"
bash "$T/add-upstream.sh"
# The step must be safe to repeat on a reused runner workspace.
bash "$T/add-upstream.sh" || { echo "FAIL: adding the upstream remote twice failed"; exit 1; }

run_daily_rebase() {
  : > "$GITHUB_OUTPUT"
  out="$(bash "$T/rebase-check.sh" 2>&1)" || { echo "$out"; echo "FAIL: daily rebase step exited non-zero (expected result=$1)"; exit 1; }
  grep -qx "result=$1" "$GITHUB_OUTPUT" || { echo "$out"; cat "$GITHUB_OUTPUT"; echo "FAIL: daily rebase step did not report result=$1"; exit 1; }
}

git checkout -q -b daily main
run_daily_rebase clean
git merge-base --is-ancestor 99.0.0 HEAD || { echo "FAIL: daily rebase did not land on 99.0.0"; exit 1; }
[ "$(git ls-files .github/workflows)" = ".github/workflows/locke-pr.yml" ] \
  || { echo "FAIL: daily workflows left: $(git ls-files .github/workflows)"; exit 1; }

# Put a patch-source conflict after the workflow-only conflict.
cd ../upstream
echo upstream > cache.txt
git commit -q -am "upstream cache change"
git tag 99.0.1
cd ../work
git checkout -q -b daily-conflict main
echo locke > model/redis/cache.txt
git commit -q -am "locke cache change"
run_daily_rebase conflict
grep -qx 'model/redis/cache.txt' "$RUNNER_TEMP/conflict.txt" \
  || { echo "FAIL: conflict report misses the patch source file"; cat "$RUNNER_TEMP/conflict.txt"; exit 1; }

# Conflicts outside the patch source are resolved: a file changed on both sides
# takes the upstream side, a file deleted upstream and edited by Locke is removed,
# and the rebase continues with the Locke-only change.
cd ../upstream
echo upstream > other.txt
echo upstream > extra.txt
git add -A && git commit -q -am "upstream adds files"
git tag 99.0.2
cd ../work
git fetch -q upstream --tags
git checkout -q -b daily-other 99.0.2
echo locke > other.txt
echo locke > extra.txt
echo locke > locke-only.txt
git add -A && git commit -q -m "locke edits"
cd ../upstream
echo changed > other.txt
git rm -q extra.txt
git commit -q -am "upstream changes and removes files"
git tag 99.0.3
cd ../work
run_daily_rebase clean
git merge-base --is-ancestor 99.0.3 HEAD || { echo "FAIL: daily rebase did not land on 99.0.3"; exit 1; }
[ "$(cat other.txt)" = "changed" ] || { echo "FAIL: file changed on both sides did not take the upstream side"; exit 1; }
[ ! -e extra.txt ] || { echo "FAIL: file deleted upstream was kept"; exit 1; }
[ "$(cat locke-only.txt)" = "locke" ] || { echo "FAIL: Locke-only change lost"; exit 1; }
[ -z "$(git status --porcelain --untracked-files=no)" ] || { echo "FAIL: rebase left a dirty tree"; exit 1; }


# A replayed commit whose only change conflicts and resolves to the upstream side
# ends up empty and is skipped; the commit after it is still replayed.
cd ../upstream
echo base > only.txt
git add -A && git commit -q -m "upstream adds only.txt"
git tag 99.0.4
cd ../work
git fetch -q upstream --tags
git checkout -q -b daily-empty 99.0.4
git rm -q -r .github/workflows && git commit -q -m "locke drops upstream workflows"
echo locke > only.txt
git commit -q -am "locke edits only.txt"
echo locke > after.txt
git add -A && git commit -q -m "locke adds after.txt"
cd ../upstream
echo changed > only.txt
git commit -q -am "upstream changes only.txt"
git tag 99.0.5
cd ../work
run_daily_rebase clean
git merge-base --is-ancestor 99.0.5 HEAD || { echo "FAIL: daily rebase did not land on 99.0.5"; exit 1; }
[ "$(cat only.txt)" = "changed" ] || { echo "FAIL: emptied commit did not take the upstream side"; exit 1; }
[ "$(cat after.txt)" = "locke" ] || { echo "FAIL: commit after the skipped one was lost"; exit 1; }
[ "$(git rev-list --count 99.0.5..HEAD)" = 2 ] || { echo "FAIL: emptied commit was not skipped"; exit 1; }
[ -z "$(git status --porcelain --untracked-files=no)" ] || { echo "FAIL: skipped rebase left a dirty tree"; exit 1; }

echo "ok"
