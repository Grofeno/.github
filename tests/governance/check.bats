# --check must find every difference, and never write.
load helper
setup() { pretend_org; pretend_repo .github; }
teardown() { no_writes; }
R=repos/Grofeno/.github

finds() { [ "$status" = 1 ] && says "$1"; }

@test "everything matches, on the organization and every repo" {
  pretend_repo project-template "$framework"
  governance --check
  [ "$status" = 0 ]; says "Repo project-template"; says "Everything matches."
}
@test "a required check was removed" {
  change $R/rulesets/1 '(.rules[]|select(.type=="required_status_checks").parameters.required_status_checks) |= map(select(.context!="PR / Secrets"))'
  governance --check --repo .github; finds "ruleset main: rules.required_status_checks"
}
@test "a rule was removed" {
  change $R/rulesets/1 '.rules |= map(select(.type!="non_fast_forward"))'
  governance --check --repo .github; finds "rules.non_fast_forward: GitHub has nothing"
}
@test "signed commits are required only on main" {
  change $R/rulesets/4 '.conditions.ref_name.include=["refs/heads/main"]'
  governance --check --repo .github; finds "ruleset signed-commits: conditions.ref_name.include"
}
@test "a rule was added" {
  change $R/rulesets/1 '.rules += [{"type":"creation"}]'
  governance --check --repo .github; finds "rules.creation"
}
@test "a ruleset was turned off" {
  change $R/rulesets/1 '.enforcement="disabled"'
  governance --check --repo .github; finds 'enforcement: GitHub has "disabled"'
}
@test "somebody can bypass a ruleset" {
  change $R/rulesets/1 '.bypass_actors=[{"actor_id":5,"actor_type":"RepositoryRole","bypass_mode":"always"}]'
  governance --check --repo .github; finds "bypass_actors"
}
@test "bypass is hidden from this login" {
  change $R/rulesets/1 'del(.bypass_actors)'
  governance --check --repo .github; finds "bypass_actors"
}
@test "a branch was excluded from a ruleset" {
  change $R/rulesets/1 '.conditions.ref_name.exclude=["refs/heads/main"]'
  governance --check --repo .github; finds "ref_name.exclude"
}
@test "a ruleset is missing" {
  change $R/rulesets 'map(select(.name!="main"))'
  governance --check --repo .github; finds "ruleset main: exists"
}
@test "a ruleset nobody asked for" {
  change $R/rulesets '. + [{"id":5,"name":"other"}]'
  governance --check --repo .github; finds "ruleset other"
}
@test "a setting that should be off is on" {
  change $R '.allow_rebase_merge=true'
  governance --check --repo .github; finds "allow_rebase_merge: GitHub has true, the file says false"
}
@test "a setting that should be on is off" {
  change $R '.delete_branch_on_merge=false'
  governance --check --repo .github; finds "delete_branch_on_merge: GitHub has false, the file says true"
}
@test "push protection was turned off" {
  change $R '.security_and_analysis.secret_scanning_push_protection.status="disabled"'
  governance --check --repo .github; finds "secret_scanning_push_protection"
}
@test "CodeQL was turned off" {
  change $R/code-scanning/default-setup '.state="not-configured"'
  governance --check --repo .github; finds "CodeQL default setup"
}
@test "the security configuration was detached" {
  change $R/code-security-configuration '.status="detached"'
  governance --check --repo .github; finds "security configuration"
}
@test "the repo never had a security configuration" {
  touch "$FAKE_GITHUB/$R/code-security-configuration.empty"
  governance --check --repo .github; finds "BY HAND    security configuration"
}
@test "the default security configuration is weaker" {
  change orgs/Grofeno/code-security/configurations/defaults '.[0].configuration.secret_scanning="disabled"'
  governance --check --org; finds "secret_scanning: GitHub has"
}
@test "the team is hidden" {
  change orgs/Grofeno/teams/admins '.privacy="secret"'
  governance --check --org; finds "privacy"
}
@test "a repo is archived" {
  change $R '.archived=true'
  governance --check --repo .github; [ "$status" = 2 ]; says "is archived"
}
@test "two rulesets share a name" {
  change $R/rulesets '. + [{"id":5,"name":"main"}]'
  governance --check --repo .github; [ "$status" = 2 ]; says "more than one ruleset"
}
@test "lists are read past the first page" {
  jq -c '.[6:]' "$FAKE_GITHUB/$R/labels.json" >"$FAKE_GITHUB/$R/labels.page2"
  change $R/labels '.[:6]'
  governance --check --repo .github; [ "$status" = 0 ]
}
@test "the team lost access" {
  put $R/teams '[{"slug":"admins","permission":"push"}]'
  governance --check --repo .github; finds "team @Grofeno/admins"
}
@test "a label changed" {
  change $R/labels 'map(if .name=="bug" then .color="000000" else . end)'
  governance --check --repo .github; finds "label bug"
}
@test "labels a repo adds for itself are fine" {
  change $R/labels '. + [{"name":"dependencies","color":"0366d6","description":null}]'
  governance --check --repo .github; [ "$status" = 0 ]
}
@test "the extra check of project-template is missing" {
  pretend_repo project-template
  governance --check --repo project-template; finds "Framework"
}
@test "the organization allows any action" {
  change orgs/Grofeno/actions/permissions '.allowed_actions="all"'
  governance --check --org; finds 'allowed_actions: GitHub has "all"'; says "to apply"
}
@test "workflow tokens can write" {
  change orgs/Grofeno/actions/permissions/workflow '.default_workflow_permissions="write"'
  governance --check --org; finds "default_workflow_permissions"
}
@test "two-factor login is not required" {
  change orgs/Grofeno '.two_factor_requirement_enabled=false'
  governance --check --org; finds "BY HAND"
}
@test "new repos get no security configuration" {
  put orgs/Grofeno/code-security/configurations/defaults '[]'
  governance --check --org; finds "default security configuration"
}
@test "the team does not exist" {
  rm "$FAKE_GITHUB/orgs/Grofeno/teams/admins.json"
  governance --check --org; finds "it does not exist"
}
@test "the team is empty" {
  put orgs/Grofeno/teams/admins/members '[]'
  governance --check --org; finds "it has no members"
}
@test "a new repo is found without listing it anywhere" {
  pretend_repo project-template "$framework"; pretend_new_repo app
  change orgs/Grofeno/repos '. + [{"name":"app","archived":false},{"name":"old","archived":true}]'
  governance --check; finds "ruleset develop: exists"; says "Repo app"; [[ $output != *"Repo old"* ]]
}
@test "no repos at all is an error, never a match" {
  put orgs/Grofeno/repos '[]'
  governance --check; [ "$status" = 2 ]
}
@test "develop is gone" {
  rm "$FAKE_GITHUB/$R/git/ref/heads/develop.json"
  governance --check --repo .github; finds "branch develop: exists"
}
@test "main is the default branch" {
  change $R '.default_branch="main"'
  governance --check --repo .github; finds "default_branch"
}
@test "develop accepts a push without its rules" {
  change $R/rulesets/3 '.rules |= map(select(.type!="pull_request"))'
  governance --check --repo .github; finds "ruleset develop: rules.pull_request"
}
@test "a failed read is an error, never a match" {
  touch "$FAKE_GITHUB/$R/rulesets/1.fail"
  governance --check --repo .github; [ "$status" = 2 ]
}
@test "a failed list is an error, never a match" {
  touch "$FAKE_GITHUB/$R/labels.fail"
  governance --check --repo .github; [ "$status" = 2 ]
}
@test "a failed optional read is an error, not a missing item" {
  touch "$FAKE_GITHUB/orgs/Grofeno/teams/admins.fail"
  governance --check --org; [ "$status" = 2 ]
}
@test "GitHub answers with another repo" {
  change $R '.full_name="Grofeno/renamed"'
  governance --check --repo .github; [ "$status" = 2 ]; says "Use that exact name"
}
