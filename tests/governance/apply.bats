# --apply must fix differences, ask first, and stop when something fails.
load helper
setup() { pretend_org; pretend_repo .github; }
R=repos/Grofeno/.github

@test "nothing to do writes nothing" {
  governance --apply --repo .github --yes; [ "$status" = 0 ]; no_writes
}
@test "without a person or --yes it changes nothing" {
  change $R '.allow_rebase_merge=true'
  governance --apply --repo .github </dev/null; [ "$status" = 2 ]; no_writes
}
@test "it writes only what differs, then checks again" {
  change $R/rulesets/1 '.enforcement="disabled"'
  governance --apply --repo .github --yes
  [ "$status" = 0 ]; says "Everything matches."
  [ "$(writes | wc -l)" -eq 1 ]; [[ $(writes) == "PUT $R/rulesets/1 "* ]]
}
@test "the organization is fixed" {
  change orgs/Grofeno/settings/immutable-releases '.enforced_repositories="none"'
  governance --apply --org --yes; [ "$status" = 0 ]
  [ "$(writes)" = 'PUT orgs/Grofeno/settings/immutable-releases {"enforced_repositories":"all"}' ]
}
@test "an organization that allows every action is limited again" {
  change orgs/Grofeno/actions/permissions '.allowed_actions="all"'
  governance --apply --org --yes; [ "$status" = 0 ]; says "Everything matches."
}
@test "a change GitHub accepts but does not keep is reported" {
  change orgs/Grofeno/settings/immutable-releases '.enforced_repositories="none"'
  touch "$FAKE_GITHUB/orgs/Grofeno/settings/immutable-releases.ignore"
  governance --apply --org --yes; [ "$status" = 1 ]; says "Checking again"; says "1 to apply"
}
@test "the rulesets wait until CodeQL is on" {
  change $R/code-scanning/default-setup '.state="not-configured"'
  change $R/rulesets/1 '.enforcement="disabled"'
  governance --apply --repo .github --yes; [ "$status" = 0 ]
  [ "$(writes | cut -d' ' -f1,2 | tr '\n' ',')" = "PATCH $R/code-scanning/default-setup,SLEEP,PUT $R/rulesets/1," ]
}
@test "CodeQL that never turns on leaves the rulesets alone" {
  change $R/code-scanning/default-setup '.state="not-configured"'
  change $R/rulesets/1 '.enforcement="disabled"'
  touch "$FAKE_GITHUB/$R/code-scanning/default-setup.stuck"
  governance --apply --repo .github --yes; [ "$status" = 2 ]; says "still not on"; [[ $(writes) != *rulesets* ]]
}
@test "without the team it changes nothing" {
  rm "$FAKE_GITHUB/orgs/Grofeno/teams/admins.json"
  put $R/teams '[]'
  governance --apply --repo .github --yes; [ "$status" = 2 ]; says "create the team first"; no_writes
}
@test "main keeps its rules when changing the default branch is refused" {
  change $R '.default_branch="main"'
  change $R/rulesets/1 '.conditions.ref_name.include=["~DEFAULT_BRANCH"]'
  touch "$FAKE_GITHUB/$R.refuse"
  governance --apply --repo .github --yes; [ "$status" = 2 ]
  [ "$(jq -c .conditions.ref_name.include "$FAKE_GITHUB/$R/rulesets/1.json")" = '["refs/heads/main"]' ]
}
@test "a missing main is created from develop" {
  rm "$FAKE_GITHUB/$R/git/ref/heads/main.json"
  governance --apply --repo .github --yes; [ "$status" = 0 ]
  writes | grep -q 'POST repos/Grofeno/.github/git/refs {"ref":"refs/heads/main"'
}
@test "a refused change stops the rest" {
  change $R '.allow_rebase_merge=true'
  change $R/rulesets/1 '.enforcement="disabled"'
  touch "$FAKE_GITHUB/$R.refuse"
  change $R/environments/production '.protection_rules=[]'
  governance --apply --repo .github --yes; [ "$status" = 2 ]; [ "$(writes | wc -l)" -eq 2 ]; [[ $(writes) != *environments* ]]
}
@test "CodeQL that cannot be turned on leaves the rulesets alone" {
  change $R/code-scanning/default-setup '.state="not-configured"'
  change $R/rulesets/1 '.enforcement="disabled"'
  touch "$FAKE_GITHUB/$R/code-scanning/default-setup.refuse"
  governance --apply --repo .github --yes; [ "$status" = 2 ]; [[ $(writes) != *rulesets* ]]
}
# A new repo after its first apply, with the admin bypass turned off by hand.
E=repos/Grofeno/app/environments/production
ready_repo() {
  pretend_new_repo app
  governance --apply --repo app --yes
  change $E '.can_admins_bypass=false'
}
check_app() { governance --check --repo app; }

@test "a new repo gets everything, in a safe order" {
  pretend_new_repo app
  governance --apply --repo app --yes
  [ "$status" = 1 ]; says "0 to apply, 1 to fix by hand."; says "Allow administrators to bypass"
  order=$(writes | grep -E 'git/refs|PATCH repos/Grofeno/app |POST repos/Grofeno/app/rulesets' | cut -d' ' -f1,2 | tr '\n' ',')
  [ "$order" = "POST repos/Grofeno/app/git/refs,POST repos/Grofeno/app/rulesets,POST repos/Grofeno/app/rulesets,POST repos/Grofeno/app/rulesets,POST repos/Grofeno/app/rulesets,PATCH repos/Grofeno/app," ]
  change $E '.can_admins_bypass=false'
  check_app; [ "$status" = 0 ]
}
@test "production loses branches and tags that must not deploy, and gets its reviewer back" {
  ready_repo
  change $E '.protection_rules=[]'
  change $E/deployment-branch-policies '.branch_policies += [{"id":98,"name":"*","type":"branch"},{"id":99,"name":"main","type":"tag"}]'
  check_app; [ "$status" = 1 ]; says "environment production: branches"; says "tag:main"; says "environment production: reviewers"
  governance --apply --repo app --yes; [ "$status" = 0 ]
  writes | grep -q "DELETE $E/deployment-branch-policies/98"
  writes | grep -q "DELETE $E/deployment-branch-policies/99"
}
@test "production open to any branch is reported" {
  ready_repo
  change $E '.deployment_branch_policy=null'
  check_app; [ "$status" = 1 ]; says "any branch"
}
@test "production with a wait is reported" {
  ready_repo
  change $E '.protection_rules += [{"type":"wait_timer","wait_timer":30}]'
  check_app; [ "$status" = 1 ]; says "wait_timer"
}
@test "production reviewed by another team is reported" {
  ready_repo
  change $E '(.protection_rules[].reviewers[]?.reviewer.slug)="others"'
  check_app; [ "$status" = 1 ]; says "Team:others"
}
