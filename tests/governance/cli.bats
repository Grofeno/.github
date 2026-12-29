# Wrong options must stop the script before it contacts GitHub.
load helper
setup() { mkdir -p "$FAKE_GITHUB"; }
refused() { [ "$status" = 2 ] && no_reads && no_writes; }

@test "no mode" { governance; refused; }
@test "an unknown option" { governance --check --force; refused; }
@test "both modes" { governance --check --apply; refused; }
@test "apply without saying where" { governance --apply --yes; refused; }
@test "a repo name with a path" { governance --check --repo ../other; refused; }
@test "a repo without a name" { governance --check --repo; refused; }
@test "help works" { governance --help; [ "$status" = 0 ]; no_reads; }
