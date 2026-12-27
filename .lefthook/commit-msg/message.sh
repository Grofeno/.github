#!/bin/sh
# Commit message format. CI runs this same file on the PR title, with STRICT=1.
# Usage: message.sh <file holding the message>
. "$(dirname "$0")/../types.sh"

subject=$(head -n 1 "$1")
if [ "${STRICT:-}" != 1 ]; then
  case $subject in
    'Merge '* | 'Revert '* | 'fixup! '* | 'squash! '*) exit 0 ;;
  esac
fi
printf '%s\n' "$subject" | grep -qE "^($types)(\([a-z0-9._/-]+\))?!?: [^ ].*$" && exit 0
echo "Use 'type(scope): description', for example 'fix(api): handle empty input'. Types: $types"
exit 1
