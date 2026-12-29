# Shared by the tests. Builds a pretend GitHub in a temporary folder where everything already matches.

ROOT=$(cd "$BATS_TEST_DIRNAME/../.." && pwd)
PATH=$BATS_TEST_DIRNAME/fake-gh:$PATH
FAKE_GITHUB=$BATS_TEST_TMPDIR/github
export PATH FAKE_GITHUB

governance() { run "$ROOT/scripts/governance.sh" "$@"; }

# put PATH JSON: what GitHub answers for PATH.
put() { mkdir -p "$(dirname "$FAKE_GITHUB/$1")"; printf '%s\n' "$2" >"$FAKE_GITHUB/$1.json"; }
# change PATH FILTER: edits that answer with jq.
change() { put "$1" "$(jq -c "$2" "$FAKE_GITHUB/$1.json")"; }

writes() { cat "$FAKE_GITHUB/writes.log" 2>/dev/null || true; }
no_writes() { [ ! -e "$FAKE_GITHUB/writes.log" ]; }
no_reads() { [ ! -e "$FAKE_GITHUB/reads.log" ]; }
says() { [[ $output == *"$1"* ]] || { echo "missing: $1"; echo "$output"; return 1; }; }

pretend_org() {
  put orgs/Grofeno '{"two_factor_requirement_enabled":true,"default_repository_permission":"none","members_can_create_repositories":false,"name":"Grofeno"}'
  put orgs/Grofeno/actions/permissions '{"enabled_repositories":"all","allowed_actions":"selected","sha_pinning_required":true,"selected_actions_url":"https://example.test"}'
  put orgs/Grofeno/actions/permissions/selected-actions '{"github_owned_allowed":true,"patterns_allowed":[],"verified_allowed":false}'
  put orgs/Grofeno/actions/permissions/workflow '{"default_workflow_permissions":"read","can_approve_pull_request_reviews":false}'
  put orgs/Grofeno/actions/permissions/fork-pr-contributor-approval '{"approval_policy":"all_external_contributors"}'
  put orgs/Grofeno/settings/immutable-releases '{"enforced_repositories":"all"}'
  put orgs/Grofeno/code-security/configurations/defaults '[{"default_for_new_repos":"all","configuration":{"name":"grofeno-default","dependency_graph":"enabled","dependabot_alerts":"enabled","dependabot_security_updates":"enabled","code_scanning_default_setup":"enabled","secret_scanning":"enabled","secret_scanning_push_protection":"enabled","private_vulnerability_reporting":"enabled"}}]'
  put orgs/Grofeno/teams/admins '{"id":7,"slug":"admins","privacy":"closed"}'
  put orgs/Grofeno/teams/admins/members '[{"login":"someone"}]'
  put orgs/Grofeno/repos '[{"name":".github","archived":false},{"name":"project-template","archived":false}]'
}

# A repo that matches, written out as GitHub returns it rather than copied from repo.json.
pretend_repo() {
  local repo=$1 extra=${2:-}
  put "repos/Grofeno/$repo" '{"full_name":"Grofeno/'"$repo"'","archived":false,"default_branch":"develop","has_issues":true,"has_wiki":true,"allow_squash_merge":true,"allow_merge_commit":true,"merge_commit_title":"MERGE_MESSAGE","merge_commit_message":"PR_TITLE","allow_rebase_merge":false,"allow_auto_merge":true,"delete_branch_on_merge":true,"allow_update_branch":true,"squash_merge_commit_title":"PR_TITLE","squash_merge_commit_message":"BLANK","security_and_analysis":{"secret_scanning":{"status":"enabled"},"secret_scanning_push_protection":{"status":"enabled"}}}'
  put "repos/Grofeno/$repo/git/ref/heads/main" '{"object":{"sha":"1111111111111111111111111111111111111111"}}'
  put "repos/Grofeno/$repo/git/ref/heads/develop" '{"object":{"sha":"1111111111111111111111111111111111111111"}}'
  put "repos/Grofeno/$repo/teams" '[{"slug":"admins","permission":"admin"}]'
  put "repos/Grofeno/$repo/code-scanning/default-setup" '{"state":"configured","languages":["actions"]}'
  put "repos/Grofeno/$repo/code-security-configuration" '{"status":"attached","configuration":{"name":"grofeno-default"}}'
  put "repos/Grofeno/$repo/rulesets" '[{"id":1,"name":"main"},{"id":2,"name":"release-tags"},{"id":3,"name":"develop"},{"id":4,"name":"signed-commits"}]'
  put "repos/Grofeno/$repo/rulesets/1" '{"id":1,"name":"main","target":"branch","source_type":"Repository","enforcement":"active","conditions":{"ref_name":{"exclude":[],"include":["refs/heads/main"]}},"bypass_actors":[],"rules":[{"type":"deletion"},{"type":"non_fast_forward"},{"type":"code_scanning","parameters":{"code_scanning_tools":[{"tool":"CodeQL","security_alerts_threshold":"high_or_higher","alerts_threshold":"none"}]}},{"type":"pull_request","parameters":{"required_approving_review_count":0,"dismiss_stale_reviews_on_push":false,"required_reviewers":[],"require_code_owner_review":false,"dismissal_restriction":{"enabled":false,"allowed_actors":[]},"require_last_push_approval":false,"required_review_thread_resolution":true,"require_extra_approval_for_unattributed_changes":true,"allowed_merge_methods":["merge"]}},{"type":"required_status_checks","parameters":{"strict_required_status_checks_policy":false,"do_not_enforce_on_create":false,"required_status_checks":['"$extra"'{"context":"PR / Secrets","integration_id":15368},{"context":"PR / Format","integration_id":15368}]}}]}'
  put "repos/Grofeno/$repo/rulesets/2" '{"id":2,"name":"release-tags","target":"tag","enforcement":"active","conditions":{"ref_name":{"exclude":[],"include":["refs/tags/v*"]}},"bypass_actors":[],"rules":[{"type":"deletion"},{"type":"non_fast_forward"},{"type":"update"}]}'
  put "repos/Grofeno/$repo/rulesets/3" "$(jq -c '.id=3 | .name="develop" | .conditions.ref_name.include=["refs/heads/develop"]
    | (.rules[] | select(.type=="pull_request").parameters.allowed_merge_methods)=["merge","squash"]' "$FAKE_GITHUB/repos/Grofeno/$repo/rulesets/1.json")"
  put "repos/Grofeno/$repo/rulesets/4" '{"id":4,"name":"signed-commits","target":"branch","enforcement":"active","conditions":{"ref_name":{"exclude":[],"include":["~ALL"]}},"bypass_actors":[],"rules":[{"type":"required_signatures"}]}'
  put "repos/Grofeno/$repo/environments/development" '{"can_admins_bypass":true,"protection_rules":[{"type":"branch_policy"}],"deployment_branch_policy":{"protected_branches":false,"custom_branch_policies":true}}'
  put "repos/Grofeno/$repo/environments/development/deployment-branch-policies" '{"branch_policies":[{"id":1,"name":"develop","type":"branch"},{"id":2,"name":"hotfix/*","type":"branch"}]}'
  put "repos/Grofeno/$repo/environments/production" '{"can_admins_bypass":false,"protection_rules":[{"type":"branch_policy"},{"type":"required_reviewers","prevent_self_review":false,"reviewers":[{"type":"Team","reviewer":{"id":7,"slug":"admins"}}]}],"deployment_branch_policy":{"protected_branches":false,"custom_branch_policies":true}}'
  put "repos/Grofeno/$repo/environments/production/deployment-branch-policies" '{"branch_policies":[{"id":3,"name":"main","type":"branch"}]}'
  put "repos/Grofeno/$repo/labels" "$(cat "$ROOT/governance/labels.json")"
}

# A new repo as GitHub creates it: no rules, no team, no develop.
pretend_new_repo() {
  put "repos/Grofeno/$1" '{"full_name":"Grofeno/'"$1"'","archived":false,"default_branch":"main","has_issues":true,"allow_squash_merge":true,"allow_merge_commit":true,"allow_rebase_merge":true,"allow_auto_merge":false,"delete_branch_on_merge":false,"allow_update_branch":false,"squash_merge_commit_title":"COMMIT_OR_PR_TITLE","squash_merge_commit_message":"COMMIT_MESSAGES","merge_commit_title":"MERGE_MESSAGE","merge_commit_message":"PR_TITLE","security_and_analysis":{"secret_scanning":{"status":"enabled"},"secret_scanning_push_protection":{"status":"enabled"}}}'
  put "repos/Grofeno/$1/git/ref/heads/main" '{"object":{"sha":"1111111111111111111111111111111111111111"}}'
  put "repos/Grofeno/$1/teams" '[]'
  put "repos/Grofeno/$1/code-scanning/default-setup" '{"state":"configured"}'
  put "repos/Grofeno/$1/code-security-configuration" '{"status":"attached","configuration":{"name":"grofeno-default"}}'
  put "repos/Grofeno/$1/rulesets" '[]'
  put "repos/Grofeno/$1/labels" '[{"name":"bug","color":"d73a4a","description":"Something is not working"}]'
}

# shellcheck disable=SC2034  # used by check.bats
framework='{"context":"Framework","integration_id":15368},'
