#!/usr/bin/env bash
# drop-upstream-workflows.sh: remove every upstream Keycloak workflow file.
#
# Locke keeps only its own workflows (.github/workflows/locke-*). A rebase onto
# an upstream release can bring upstream workflow files back, either as new files
# or as modify/delete conflicts on files Locke removed. Run this inside the
# repository (also in the middle of a rebase) to delete them again, in the index
# and in the working tree.
#
#   ./scripts/drop-upstream-workflows.sh
set -euo pipefail

git ls-files -z -- .github/workflows | while IFS= read -r -d '' f; do
  case "$f" in
    .github/workflows/locke-*) ;;
    *) printf '%s\0' "$f" ;;
  esac
done | sort -zu | while IFS= read -r -d '' f; do
  echo "dropping upstream workflow ${f}"
  git rm -q -f --ignore-unmatch -- "$f"
done
