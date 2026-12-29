#!/usr/bin/env bash
# Compares GitHub settings with the files in governance/, and applies them on request.
# Works with the bash 3.2 that macOS ships. See governance/README.md.
set -euo pipefail

readonly ORG=Grofeno
export GH_HOST=github.com
unset CDPATH   # it would make cd print the folder below

DIR=$(cd "$(dirname "$0")/../governance" && pwd)
readonly DIR

MODE='' SCOPE=all REPO='' YES=0
APPLYING=0    # 1 while settings are being written
FIXABLE=0     # differences --apply can fix
MANUAL=0      # differences a person must fix
TEAM_READY=1
DIFFERENT=0   # result of the last compare

# Exit codes: 0 everything matches, 1 something differs, 2 the script could not finish.
# Anything unexpected ends as 2, so a failed read is never mistaken for a result.
FINISHED=0
trap '[ "$FINISHED" = 1 ] || exit 2' EXIT
finish() { FINISHED=1; exit "$1"; }
die() { echo "Error: $*" >&2; exit 2; }

usage() {
  cat <<'EOF'
Usage:
  governance.sh --check                       the organization and all its repos
  governance.sh --check --org                 the organization only
  governance.sh --check --repo NAME           one repo
  governance.sh --apply --org [--yes]
  governance.sh --apply --repo NAME [--yes]

--check only reads. --apply shows the changes and asks first; --yes skips the question.
EOF
}

# --- GitHub ---

get() { gh api "$1" || die "could not read $1"; }

# Prints null when GitHub answers 404 or with nothing. Every other failure stops the script.
get_optional() {
  local out err
  err=$(mktemp)
  if out=$(gh api "$1" 2>"$err"); then
    rm -f "$err"
    printf '%s\n' "${out:-null}"
  elif grep -q '(HTTP 404)' "$err"; then
    rm -f "$err"
    echo null
  else
    cat "$err" >&2
    rm -f "$err"
    die "could not read $1"
  fi
}

# Reads every page of a list. The second argument is the key that holds it, if any.
get_list() {
  gh api --paginate --slurp "$1" | jq -c --arg key "${2:-}" \
    'map(if $key == "" then . else .[$key] end) | add // []' || die "could not read $1"
}

send() {
  echo "  $1 $2"
  gh api --method "$1" "$2" --input - <<<"$3" >/dev/null || die "GitHub refused $1 $2. Earlier changes stay applied; fix the cause and run it again."
}

# --- Comparing ---

# compare LABEL WANT LIVE: prints one line per different value and sets DIFFERENT.
compare() {
  local lines
  lines=$(jq -rn --argjson want "$2" --argjson live "$3" '
    def flat($path):
      if type == "object" and length > 0
      then to_entries[] | .key as $key | .value | flat($path + [$key])
      else { key: ($path | join(".")), value: { is: . } } end;
    def show: if . == null then "nothing" else .is | tojson end;
    ([$want | flat([])] | from_entries) as $w
    | ([$live | flat([])] | from_entries) as $l
    | ($w + $l | keys[]) as $key
    | select($w[$key] != $l[$key])
    | "\($key): GitHub has \($l[$key] | show), the file says \($w[$key] | show)"')
  DIFFERENT=0
  if [ -n "$lines" ]; then
    DIFFERENT=1
    if [ "$APPLYING" = 0 ]; then
      FIXABLE=$((FIXABLE + 1))
      while IFS= read -r line; do echo "  DIFFERENT  $1: $line"; done <<<"$lines"
    fi
  fi
}

by_hand() {
  if [ "$APPLYING" = 0 ]; then
    MANUAL=$((MANUAL + 1))
    echo "  BY HAND    $1"
  fi
}

# Like compare, for settings the script only reports.
compare_by_hand() {
  local before=$FIXABLE
  compare "$@"
  if [ "$FIXABLE" != "$before" ]; then
    FIXABLE=$before
    by_hand "$1: change it in the GitHub settings."
  fi
}

# Keeps only the keys of LIVE that WANT has, so settings we don't manage are ignored.
only_managed() {
  jq -cn --argjson want "$1" --argjson live "$2" '
    def pick($w):
      if ($w | type) == "object"
      then . as $l | $w | with_entries(.key as $k | .value as $v | .value = (if ($l | type) == "object" then $l[$k] else null end | pick($v)))
      else . end;
    $live | pick($want)'
}

should_write() { [ "$APPLYING" = 1 ] && [ "$DIFFERENT" = 1 ]; }

# --- Organization ---

check_team() {
  local slug team members
  slug=$(jq -r .team.slug "$DIR/org.json")
  team=$(get_optional "orgs/$ORG/teams/$slug")
  if [ "$team" = null ]; then
    TEAM_READY=0
    by_hand "team @$ORG/$slug: it does not exist, or your login cannot see it (it needs admin:org)."
    return
  fi
  compare_by_hand "team @$ORG/$slug" "$(jq -c '.team | {privacy}' "$DIR/org.json")" "$(jq -c '{privacy}' <<<"$team")"
  members=$(get_list "orgs/$ORG/teams/$slug/members?per_page=100")
  if [ "$(jq length <<<"$members")" = 0 ]; then
    TEAM_READY=0
    by_hand "team @$ORG/$slug: it has no members."
  fi
}

org_sections() {
  local paths path want live allowed
  paths=$(jq -r '.sections | keys_unsorted[]' "$DIR/org.json")
  while IFS= read -r path <&3; do
    want=$(jq -c --arg path "$path" '.sections[$path]' "$DIR/org.json")
    # GitHub refuses to show the list of allowed actions while every action is allowed.
    live='{}' allowed=selected
    if [ "$path" = actions/permissions/selected-actions ]; then
      allowed=$(get "orgs/$ORG/actions/permissions")
      allowed=$(jq -r .allowed_actions <<<"$allowed")
    fi
    if [ "$allowed" = selected ]; then live=$(get "orgs/$ORG/$path"); fi
    live=$(only_managed "$want" "$live")
    compare "$path" "$want" "$live"
    if should_write; then send PUT "orgs/$ORG/$path" "$want"; fi
  done 3<<<"$paths"
}

org_by_hand() {
  local want live
  want=$(jq -c .by_hand "$DIR/org.json")
  live=$(get "orgs/$ORG")
  live=$(only_managed "$want" "$live")
  compare_by_hand "organization" "$want" "$live"

  want=$(jq -c '.security_configuration | .settings + {name, default_for_new_repos}' "$DIR/org.json")
  live=$(get "orgs/$ORG/code-security/configurations/defaults")
  live=$(jq -c --argjson want "$want" '
    [.[] | select(.configuration.name == $want.name) | .configuration + {default_for_new_repos}] | first // {}' <<<"$live")
  live=$(only_managed "$want" "$live")
  compare_by_hand "default security configuration" "$want" "$live"
}

run_org() {
  echo "Organization $ORG"
  check_team
  org_sections
  org_by_hand
}

# --- One repo ---

# The rules for every repo, plus the checks only this one requires.
wanted() {
  jq -c --arg repo "$REPO" '
    (.extra_checks[$repo] // [] | map({ context: ., integration_id: 15368 })) as $extra
    | (.rulesets[].rules[] | select(.type == "required_status_checks").parameters.required_status_checks) += $extra
  ' "$DIR/repo.json"
}

# Creates whichever of the two is missing from the other one.
repo_branches() {
  local name other exists sha
  for name in develop main; do
    exists=$(get_optional "repos/$ORG/$REPO/git/ref/heads/$name")
    [ "$exists" = null ] || continue
    compare "branch $name" '{"exists":true}' '{"exists":false}'
    if should_write; then
      other=main
      [ "$name" = develop ] || other=develop
      sha=$(get "repos/$ORG/$REPO/git/ref/heads/$other" | jq -er .object.sha)
      send POST "repos/$ORG/$REPO/git/refs" "$(jq -cn --arg ref "refs/heads/$name" --arg sha "$sha" '{ref: $ref, sha: $sha}')"
    fi
  done
}

repo_settings() {
  local want live body
  want=$(jq -c .settings <<<"$1")
  live=$(only_managed "$want" "$2")
  compare "settings" "$want" "$live"
  if should_write; then
    # GitHub can refuse these two when they are sent without a change.
    body=$(jq -c --argjson live "$live" '
      if .default_branch == $live.default_branch then del(.default_branch) else . end
      | if .security_and_analysis == $live.security_and_analysis then del(.security_and_analysis) else . end' <<<"$want")
    send PATCH "repos/$ORG/$REPO" "$body"
  fi
}

repo_team() {
  local slug teams live
  slug=$(jq -r .team.slug "$DIR/org.json")
  teams=$(get_list "repos/$ORG/$REPO/teams?per_page=100")
  live=$(jq -c --arg slug "$slug" '{permission: ([.[] | select(.slug == $slug) | .permission] | first)}' <<<"$teams")
  compare "team @$ORG/$slug" '{"permission":"admin"}' "$live"
  if should_write; then send PUT "orgs/$ORG/teams/$slug/repos/$ORG/$REPO" '{"permission":"admin"}'; fi
}

# The CodeQL rule blocks every merge while CodeQL is off, so this runs before the rulesets.
repo_codeql() {
  local live tries=0
  live=$(get "repos/$ORG/$REPO/code-scanning/default-setup")
  compare "CodeQL default setup" '{"state":"configured"}' "$(jq -c '{state}' <<<"$live")"
  should_write || return 0
  send PATCH "repos/$ORG/$REPO/code-scanning/default-setup" '{"state":"configured"}'
  until [ "$(get "repos/$ORG/$REPO/code-scanning/default-setup" | jq -r .state)" = configured ]; do
    tries=$((tries + 1))
    [ "$tries" -lt 30 ] || die "CodeQL is still not on after 5 minutes. The rulesets were not changed. Look at the repo's Actions tab, then run it again."
    sleep 10
  done
}

repo_rulesets() {
  local list names name want ids id live
  # Same shape on both sides: rules by type, and no order in lists.
  local normalize='{
      target, enforcement, bypass_actors, conditions,
      rules: (.rules | group_by(.type)
        | map({ key: .[0].type, value: (map(.parameters // {}) | if length == 1 then .[0] else . end) }) | from_entries)
    } | walk(if type == "array" then sort else . end)'
  list=$(get_list "repos/$ORG/$REPO/rulesets?includes_parents=false&per_page=100")
  names=$(jq -r '.rulesets[].name' <<<"$1")
  while IFS= read -r name <&3; do
    want=$(jq -c --arg name "$name" '.rulesets[] | select(.name == $name)' <<<"$1")
    ids=$(jq -r --arg name "$name" '.[] | select(.name == $name) | .id' <<<"$list")
    case $ids in
      '')
        compare "ruleset $name" '{"exists":true}' '{"exists":false}'
        if should_write; then send POST "repos/$ORG/$REPO/rulesets" "$want"; fi
        continue ;;
      *$'\n'*) die "$REPO has more than one ruleset called $name. Delete the extra one by hand." ;;
    esac
    id=$ids
    live=$(get "repos/$ORG/$REPO/rulesets/$id")
    compare "ruleset $name" "$(jq -c "$normalize" <<<"$want")" "$(jq -c "$normalize" <<<"$live")"
    if should_write; then send PUT "repos/$ORG/$REPO/rulesets/$id" "$want"; fi
  done 3<<<"$names"

  names=$(jq -r --argjson want "$1" '.[].name | select(. as $n | [$want.rulesets[].name] | index([$n]) | not)' <<<"$list")
  [ -n "$names" ] || return 0
  while IFS= read -r name; do by_hand "ruleset $name: it is not in governance/repo.json."; done <<<"$names"
}

repo_environments() {
  local names name base want live bypass policies team body extra id
  names=$(jq -r '.environments[].name' <<<"$1")
  [ -n "$names" ] || return 0
  while IFS= read -r name <&3; do
    base="repos/$ORG/$REPO/environments/$name"
    want=$(jq -c --arg name "$name" '.environments[] | select(.name == $name) | del(.name)' <<<"$1")
    live=$(get_optional "$base")
    if [ "$live" = null ] && [ "$APPLYING" = 0 ]; then
      compare "environment $name" '{"exists":true}' '{"exists":false}'
      continue
    fi
    bypass=$(jq -r 'if . == null then "new" else .can_admins_bypass end' <<<"$live")
    policies='[]'
    if [ "$(jq '.deployment_branch_policy.custom_branch_policies // false' <<<"$live")" = true ]; then
      policies=$(get_list "$base/deployment-branch-policies?per_page=100" branch_policies)
    fi
    live=$(jq -c --argjson policies "$policies" '
      if . == null then { exists: false } else
        (.protection_rules // []) as $rules
        | ([$rules[] | select(.type == "required_reviewers")] | first) as $review
        | {
            wait_timer: ([$rules[] | select(.type == "wait_timer") | .wait_timer] | first // 0),
            prevent_self_review: ($review.prevent_self_review // false),
            reviewers: [$review.reviewers[]? | "\(.type):\(.reviewer.slug // .reviewer.login)"] | sort,
            branches: (
              if .deployment_branch_policy == null then "any branch"
              elif .deployment_branch_policy.protected_branches then "any protected branch"
              else [$policies[] | if .type == "tag" then "tag:\(.name)" else .name end] | sort end)
          }
      end' <<<"$live")
    compare "environment $name" "$(jq -c '.reviewers |= sort | .branches |= sort' <<<"$want")" "$live"
    # GitHub turns this on for every new environment, and it skips the approval.
    if [ "$(jq '.reviewers | length' <<<"$want")" != 0 ] && [ "$bypass" != false ] && [ "$bypass" != new ]; then
      by_hand "environment $name: turn off 'Allow administrators to bypass configured protection rules'."
    fi
    should_write || continue

    team=$(get "orgs/$ORG/teams/$(jq -r .team.slug "$DIR/org.json")")
    body=$(jq -c --argjson team "$team" '{
        wait_timer, prevent_self_review,
        reviewers: [.reviewers[] | if . == "Team:\($team.slug)" then { type: "Team", id: $team.id } else error("unknown reviewer \(.)") end],
        deployment_branch_policy: { protected_branches: false, custom_branch_policies: true }
      }' <<<"$want")
    send PUT "$base" "$body"
    policies=$(get_list "$base/deployment-branch-policies?per_page=100" branch_policies)
    # An extra branch here could deploy, so it is removed.
    extra=$(jq -r --argjson want "$want" '.[] | select(.type == "tag" or (.name | IN($want.branches[]) | not)) | .id' <<<"$policies")
    for id in $extra; do send DELETE "$base/deployment-branch-policies/$id" '{}'; done
    extra=$(jq -c --argjson live "$policies" '
      .branches[] | select(IN($live[] | select(.type != "tag") | .name) | not) | { name: ., type: "branch" }' <<<"$want")
    [ -n "$extra" ] || continue
    while IFS= read -r body <&4; do send POST "$base/deployment-branch-policies" "$body"; done 4<<<"$extra"
  done 3<<<"$names"
}

repo_labels() {
  local list wants want name live
  list=$(get_list "repos/$ORG/$REPO/labels?per_page=100")
  wants=$(jq -c '.[]' "$DIR/labels.json")
  while IFS= read -r want <&3; do
    name=$(jq -r .name <<<"$want")
    live=$(jq -c --arg name "$name" '
      [.[] | select((.name | ascii_downcase) == ($name | ascii_downcase)) | { name, color, description }] | first // { exists: false }' <<<"$list")
    compare "label $name" "$want" "$live"
    should_write || continue
    if [ "$live" = '{"exists":false}' ]; then
      send POST "repos/$ORG/$REPO/labels" "$want"
    else
      send PATCH "repos/$ORG/$REPO/labels/$(jq -r '.name | @uri' <<<"$live")" "$(jq -c '{ new_name: .name, color, description }' <<<"$want")"
    fi
  done 3<<<"$wants"
}

repo_security_configuration() {
  local want live
  want=$(jq -c '{ name: .security_configuration.name, attached: true }' "$DIR/org.json")
  live=$(get_optional "repos/$ORG/$REPO/code-security-configuration")
  live=$(jq -c '{ name: .configuration.name, attached: (.status == "attached" or .status == "enforced") }' <<<"$live")
  compare_by_hand "security configuration" "$want" "$live"
}

run_repo() {
  local want live
  echo "Repo $REPO"
  want=$(wanted)
  live=$(get "repos/$ORG/$REPO")
  # GitHub ignores case and follows renames, so a wrong name could reach another repo.
  [ "$(jq -r .full_name <<<"$live")" = "$ORG/$REPO" ] || die "GitHub calls this repo $(jq -r .full_name <<<"$live"). Use that exact name."
  [ "$(jq -r .archived <<<"$live")" = false ] || die "$REPO is archived."
  repo_branches
  repo_team
  repo_codeql
  repo_rulesets "$want"
  # After the rulesets: a rule for "the default branch" would leave main as soon as this changes it.
  repo_settings "$want" "$live"
  repo_environments "$want"
  repo_labels
  repo_security_configuration
}

# --- Command line ---

run_all() {
  local repos
  FIXABLE=0 MANUAL=0
  case $SCOPE in
    org) run_org ;;
    repo) run_repo ;;
    all)
      run_org
      repos=$(get_list "orgs/$ORG/repos?per_page=100")
      repos=$(jq -er '[.[] | select(.archived | not) | .name] | sort[]' <<<"$repos") || die "GitHub lists no repos."
      while IFS= read -r REPO <&5; do run_repo; done 5<<<"$repos" ;;
  esac
}

report() {
  if [ $((FIXABLE + MANUAL)) = 0 ]; then
    echo "Everything matches."
    finish 0
  fi
  echo "$FIXABLE to apply, $MANUAL to fix by hand."
  finish 1
}

confirm() {
  local target answer
  [ "$YES" = 0 ] || return 0
  [ -t 0 ] || die "nobody is here to confirm. Review the changes above, then add --yes."
  target=$ORG
  [ "$SCOPE" = org ] || target=$REPO
  printf 'Type %s to apply these changes: ' "$target"
  read -r answer
  [ "$answer" = "$target" ] || die "not confirmed. Nothing was changed."
}

while [ $# -gt 0 ]; do
  case $1 in
    --check | --apply)
      [ -z "$MODE" ] || die "use --check or --apply, once."
      MODE=${1#--} ;;
    --org)
      [ "$SCOPE" = all ] || die "use --org or --repo, once."
      SCOPE=org ;;
    --repo)
      [ "$SCOPE" = all ] || die "use --org or --repo, once."
      [[ ${2:-} =~ ^[A-Za-z0-9._-]+$ ]] || die "--repo needs the name of a repo, without the organization."
      SCOPE=repo REPO=$2
      shift ;;
    --yes) YES=1 ;;
    -h | --help) usage; finish 0 ;;
    *) usage >&2; die "unknown option $1" ;;
  esac
  shift
done

[ -n "$MODE" ] || { usage >&2; die "choose --check or --apply."; }
[ "$MODE" = check ] || [ "$SCOPE" != all ] || die "--apply needs --org or --repo NAME."
for tool in gh jq; do command -v "$tool" >/dev/null || die "$tool is not installed."; done

run_all
[ "$MODE" = apply ] || report
[ "$FIXABLE" -gt 0 ] || report
if [ "$SCOPE" = repo ]; then
  check_team
  [ "$TEAM_READY" = 1 ] || die "create the team first. Nothing was changed."
fi
confirm
echo "Applying"
APPLYING=1
run_all
APPLYING=0
echo "Checking again"
run_all
report
