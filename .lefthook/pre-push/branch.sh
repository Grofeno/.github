#!/bin/sh
# Branch name format. CI runs this same file, with BRANCH set.
# Arguments are ignored: git passes the remote's name and URL to pre-push.
. "$(dirname "$0")/../types.sh"

name=${BRANCH:-$(git branch --show-current)}
case $name in
  '' | main | develop) exit 0 ;;
  hotfix/?*) exit 0 ;;
esac
printf '%s\n' "$name" | grep -qE "^($types)/(([A-Z][A-Z0-9]*-)?[0-9]+-)?[a-z0-9]+(-[a-z0-9]+)*$" && exit 0
echo "Branch must be 'type/short-name', for example 'feat/12-export-csv' or 'docs/fix-typo'. Types: $types"
echo "Rename it with: git branch -m <new-name>"
exit 1
