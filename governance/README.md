# Governance

The GitHub settings every Grofeno repo has, as files. All repos follow the same rules. `scripts/governance.sh` compares the files with GitHub and applies them. You run it from your computer with your own login; nothing runs it automatically.

| File | Holds |
|---|---|
| `repo.json` | Settings, branch rules and environments for every repo |
| `labels.json` | Labels every repo has. A repo may add its own. |
| `org.json` | Organization settings, the `admins` team and the default security configuration |

## Branch rules

| Rule | `develop` | `main` |
|---|---|---|
| Used for | Daily work; the default branch | Releases |
| Pull request, resolved threads and passing checks | Yes | Yes |
| CodeQL finds nothing high or critical | Yes | Yes |
| No deletion or force push | Yes | Yes |
| Merge method | Squash, or a merge commit to sync from `main` | Merge commit |

Every branch, not only these two, accepts only signed commits. Nobody can bypass these rules, owners included. GitHub can't check that a merge commit into `develop` comes from `main`; that part is up to you. Tags that start with `v` can't be moved or deleted.

## Use it

Needs `gh`, `jq` and a login that can read the organization: `gh auth refresh -s admin:org`.

```sh
scripts/governance.sh --check                  # the organization and all its repos; only reads
scripts/governance.sh --apply --repo my-app    # one repo, new or existing
scripts/governance.sh --apply --org            # the organization
```

`--apply` shows the changes and asks before writing. It exits with 0 when everything matches, 1 when something differs, and 2 when it could not finish.

- **Change a rule:** edit the file, merge it, then apply it to each repo.
- **`BY HAND` lines:** the script only reports these. Fix them in the GitHub settings. A new repo always has one: GitHub lets administrators skip the production approval until you turn that off.
- It never deletes a ruleset, label or environment. It does remove branches that should not be able to deploy.

## Test it

```sh
shellcheck scripts/governance.sh tests/governance/fake-gh/* tests/governance/helper.bash
bats tests/governance
```

Each script with tests has its own folder in `tests/`, named after it. These tests use a pretend GitHub in a temporary folder and never touch the real one.
