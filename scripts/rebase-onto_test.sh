#!/usr/bin/env bash
# End-to-end test for rebase-onto.sh: a rebase whose only conflict is an upstream
# change to a workflow file Locke deleted finishes without a conflict exit, and no
# upstream workflow file is left. The build steps run against a stub wrapper.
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
git add -A && git commit -q -m base
cd ..

git clone -q upstream work
cd work
git config user.name test
git config user.email test@example.com
mkdir -p model/redis
printf '<project><parent><version>1.0.0</version></parent></project>\n' > model/redis/pom.xml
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

echo "ok"
