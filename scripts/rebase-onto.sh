#!/usr/bin/env bash
# rebase-onto.sh: rebase the Locke patch set onto a target upstream Keycloak tag.
#
# Automates every mechanical step (fetch, squash, rebase, version bump, build) and
# stops with a precise, machine-parseable checklist at the two gates that need a
# human: git merge conflicts, and new/changed upstream SPI methods.
#
#   ./scripts/rebase-onto.sh 26.7.0 [source-branch]
#
# Env:
#   UPSTREAM_REMOTE  remote pointing at keycloak/keycloak (default: origin)
#
# Exit codes (consumed by .github/workflows/locke-bump.yml):
#   0  success: locke-<target> builds clean
#   3  git rebase conflict (human must resolve)
#   4  compile failure, almost always new upstream SPI methods (human must implement)
#   5  dist build failure (deeper breakage)
set -uo pipefail

TARGET="${1:?usage: rebase-onto.sh <keycloak-version> [source-branch]}"
SRC="${2:-main}"
UPSTREAM_REMOTE="${UPSTREAM_REMOTE:-origin}"
WORK="locke-${TARGET}"
INTERFACES="RealmModel UserModel ClientModel RoleModel GroupModel ClientScopeModel UserLoginFailureModel ClientSessionModel UserSessionModel"

log(){ echo "[rebase-onto] $*"; }

log "fetching upstream tag ${TARGET} from ${UPSTREAM_REMOTE}"
git fetch --no-tags "${UPSTREAM_REMOTE}" "tag" "${TARGET}" || { echo "::ERROR:: cannot fetch tag ${TARGET}"; exit 2; }

# Locke patch base = parent of the first commit that introduced model/redis.
FIRST_REDIS=$(git log --reverse --format='%H' "${SRC}" -- model/redis | head -1)
[ -z "${FIRST_REDIS}" ] && { echo "::ERROR:: no model/redis commits on ${SRC}"; exit 2; }
BASE=$(git rev-parse "${FIRST_REDIS}^")
log "patch base = ${BASE:0:12}; squashing $(git rev-list --count "${BASE}..${SRC}") Locke commits"

# Fresh work branch carrying the whole Locke patch as one commit.
git branch -f "${WORK}" "${SRC}"
git checkout "${WORK}"
git reset --soft "${BASE}"
git commit -q -m "Locke patch set (squashed for ${TARGET})"

# Keep a copy outside the work tree: a rebase in progress rewrites scripts/.
DROP_WORKFLOWS="$(mktemp)"
cp scripts/drop-upstream-workflows.sh "${DROP_WORKFLOWS}"

log "rebasing onto ${TARGET}"
if ! git rebase --onto "${TARGET}" "${BASE}" "${WORK}"; then
  # Upstream changes to workflow files Locke deleted show up as modify/delete
  # conflicts. They are not real conflicts: drop those files and carry on.
  while [ -n "$(git diff --name-only --diff-filter=U)" ]; do
    bash "${DROP_WORKFLOWS}" >/dev/null
    [ -n "$(git diff --name-only --diff-filter=U)" ] && break
    if ! GIT_EDITOR=true git rebase --continue >/tmp/locke-rebase-continue.log 2>&1; then
      # A later commit may conflict again; the next pass handles that.
      [ -n "$(git diff --name-only --diff-filter=U)" ] && continue
      echo "::ERROR:: git rebase --continue failed without conflicts:"
      sed 's/^/  /' /tmp/locke-rebase-continue.log
      exit 2
    fi
  done
fi
if [ -d "$(git rev-parse --git-path rebase-merge)" ] || [ -d "$(git rev-parse --git-path rebase-apply)" ]; then
  echo "::CONFLICT:: rebase hit conflicts in:"
  git diff --name-only --diff-filter=U | sed 's/^/  /'
  echo "Resolve each, 'git add' them, run 'git rebase --continue', then re-run the"
  echo "build steps (steps 'bump' + 'compile' + 'dist' below) by hand or re-invoke after committing."
  exit 3
fi

log "dropping upstream workflow files that came back with the rebase"
bash "${DROP_WORKFLOWS}"

log "bumping model/redis/pom.xml parent version to ${TARGET}"
# Bump the <version> inside the <parent> block, independent of child-element order
# (the cherry-picked pom keeps its old parent version, which makes the reactor look
# for keycloak-model-redis at the wrong version and fail the dist build).
perl -0pi -e "s{(<parent>.*?<version>)[^<]+(</version>.*?</parent>)}{\${1}${TARGET}\${2}}s" model/redis/pom.xml
if ! grep -q "<version>${TARGET}</version>" model/redis/pom.xml; then
  echo "::ERROR:: failed to bump model/redis/pom.xml parent version to ${TARGET}"; exit 2
fi
git add model/redis/pom.xml

# Locke never runs Dependabot. As a distribution that tracks upstream Keycloak, it
# inherits dependency versions through this rebase, not through independent bumps.
# Upstream ships a .github/dependabot.yml; strip it on every rebase so the fork never
# reopens scheduled version-bump PRs (which would diverge Locke from upstream).
if [ -f .github/dependabot.yml ]; then
  log "removing inherited upstream .github/dependabot.yml (Locke does not auto-bump deps)"
  git rm -q --ignore-unmatch .github/dependabot.yml >/dev/null 2>&1 || rm -f .github/dependabot.yml
fi

git commit -q --amend --no-edit

log "compiling model/redis against ${TARGET}"
if ! ./mvnw -q -pl model/redis -am -DskipTests compile 2>/tmp/locke-bump-compile.log; then
  echo "::NEWMETHODS:: model/redis did not compile. Most likely new/changed upstream SPI methods."
  echo ""
  echo "Methods ADDED to interfaces Locke implements ($BASE -> $TARGET):"
  for iface in ${INTERFACES}; do
    f="server-spi/src/main/java/org/keycloak/models/${iface}.java"
    added=$(git diff "${BASE}" "${TARGET}" -- "${f}" 2>/dev/null \
      | grep -E '^\+' | grep -vE '^\+\+\+' \
      | grep -E '\b(void|int|long|boolean|String|Stream|List|Map|Set|Optional)\b.*\(.*\);' \
      | sed 's/^+//;s/^[[:space:]]*//')
    [ -n "${added}" ] && { echo "  ### ${iface}:"; echo "${added}" | sed 's/^/    /'; }
  done
  echo ""
  echo "Compiler errors:"
  grep -E "does not override|cannot find symbol|incompatible types|ERROR.*\.java:" /tmp/locke-bump-compile.log | head -25 | sed 's/^/  /'
  echo ""
  echo "Implement the methods on the matching adapters (e.g. RealmModel -> RealmAdapter + entities/CachedRealm),"
  echo "mirroring model/infinispan, then commit on ${WORK} and re-run the build."
  exit 4
fi

log "building dist against ${TARGET}"
if ! ./mvnw -q -pl quarkus/dist -am -DskipTests install 2>/tmp/locke-bump-dist.log; then
  echo "::DISTFAIL:: model/redis compiled but the dist build failed (Quarkus wiring or packaging)."
  grep -E "ERROR|BUILD FAILURE" /tmp/locke-bump-dist.log | head -25 | sed 's/^/  /'
  exit 5
fi

echo "::SUCCESS:: ${WORK} builds against Keycloak ${TARGET}."
echo "Release it with:"
echo "  git push <remote> ${WORK}"
echo "  git tag -a ${TARGET}-1 -m 'Locke ${TARGET}-1' && git push <remote> ${TARGET}-1"
