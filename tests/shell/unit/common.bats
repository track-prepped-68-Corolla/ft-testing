#!/usr/bin/env bats
# Unit tests for scripts/lib/common.sh

load ../helpers/load

setup() {
  source "${LIB_DIR}/common.sh"
  cd "${BATS_TEST_TMPDIR}"
}

@test "gitignore_add appends the pattern" {
  gitignore_add .gitignore "/var/git/"
  run cat .gitignore
  [ "$status" -eq 0 ]
  [ "$output" = "/var/git/" ]
}

@test "gitignore_add is idempotent" {
  gitignore_add .gitignore "/var/git/"
  gitignore_add .gitignore "/var/git/"
  gitignore_add .gitignore "/var/git/"
  run wc -l < .gitignore
  [ "$output" -eq 1 ]
}

@test "gitignore_add preserves existing entries" {
  printf '/foo\n' > .gitignore
  gitignore_add .gitignore "/var/git/"
  run cat .gitignore
  [ "${lines[0]}" = "/foo" ]
  [ "${lines[1]}" = "/var/git/" ]
}

@test "is_json_object accepts an object" {
  printf '{}' > a.json
  run is_json_object a.json
  [ "$status" -eq 0 ]
}

@test "is_json_object accepts an object with leading content" {
  printf '{ "system": "x86_64-linux" }\n' > a.json
  run is_json_object a.json
  [ "$status" -eq 0 ]
}

@test "is_json_object rejects an empty file" {
  : > a.json
  run is_json_object a.json
  [ "$status" -ne 0 ]
}

@test "is_json_object rejects non-JSON" {
  printf 'error: boom\n' > a.json
  run is_json_object a.json
  [ "$status" -ne 0 ]
}

@test "nixos_anywhere uses an installed binary when present" {
  setup_mockbin
  mock nixos-anywhere 'printf "installed %s\n" "$*"'
  mock nix 'printf "nix %s\n" "$*"'
  run nixos_anywhere --flake .#x --extra-files /tmp/y root@host
  [ "$status" -eq 0 ]
  [[ "$output" == installed* ]]
  [[ "$output" == *"--flake .#x"* ]]
}

@test "nixos_anywhere falls back to nix run when not installed" {
  setup_mockbin
  command -v nixos-anywhere >/dev/null 2>&1 && skip "nixos-anywhere present in test env"
  mock nix 'printf "nix %s\n" "$*"'
  run nixos_anywhere --flake .#x root@host
  [ "$status" -eq 0 ]
  [[ "$output" == "nix run"* ]]
  [[ "$output" == *"github:nix-community/nixos-anywhere"* ]]
  [[ "$output" == *"--flake .#x"* ]]
}

@test "git_push_branch pushes the current branch" {
  setup_mockbin
  mock git 'case "$1" in rev-parse) echo work ;; push) printf "push %s\n" "$*"; exit 0 ;; esac'
  run git_push_branch
  [ "$status" -eq 0 ]
  [[ "$output" == *"push -u origin work"* ]]
}

@test "git_push_branch retries on failure then succeeds" {
  setup_mockbin
  mock sleep ':'
  mock git '
    case "$1" in
      rev-parse) echo work ;;
      push)
        n=$(cat "$BATS_TEST_TMPDIR/n" 2>/dev/null || echo 0); n=$((n + 1))
        echo "$n" > "$BATS_TEST_TMPDIR/n"
        [ "$n" -ge 3 ]
        ;;
    esac'
  run git_push_branch
  [ "$status" -eq 0 ]
  [ "$(cat "$BATS_TEST_TMPDIR/n")" -eq 3 ]
  [[ "$output" == *"retrying"* ]]
}

@test "git_push_branch warns but does not fail when push never succeeds" {
  setup_mockbin
  mock sleep ':'
  mock git 'case "$1" in rev-parse) echo work ;; push) exit 1 ;; esac'
  run git_push_branch
  [ "$status" -eq 0 ]
  [[ "$output" == *"WARN"* ]]
  [[ "$output" == *"ft capture"* ]]
}

# --- deploy staging helpers -------------------------------------------------

make_checkout() {
  init_git_repo src
  printf 'tracked\n' > src/tracked.nix
  mkdir -p src/machines/demo
  printf '{}\n' > src/machines/demo/facter.json
  printf 'result\n' > src/.gitignore
  git -C src add -A
  git -C src commit -qm init
  printf 'plaintext scratch\n' > src/untracked.txt
  ln -s /nix/store/fake src/result
}

@test "stage_repo copies .git and tracked files only" {
  make_checkout
  stage_repo src dest
  [ -d dest/.git ]
  [ -f dest/tracked.nix ]
  [ -f dest/machines/demo/facter.json ]
  [ -f dest/.gitignore ]
  [ ! -e dest/untracked.txt ]
  [ ! -e dest/result ]
  # The staged copy is a working checkout of the same commit.
  [ "$(git -C dest rev-parse HEAD)" = "$(git -C src rev-parse HEAD)" ]
}

@test "stage_repo carries uncommitted edits to tracked files" {
  make_checkout
  printf 'edited\n' > src/tracked.nix
  stage_repo src dest
  [ "$(cat dest/tracked.nix)" = "edited" ]
}

@test "stage_repo tolerates a tracked file deleted from the working tree" {
  make_checkout
  rm src/tracked.nix
  run stage_repo src dest
  [ "$status" -eq 0 ]
  [ -f dest/machines/demo/facter.json ]
  [ ! -e dest/tracked.nix ]
}

@test "stage_repo replaces a previous staging copy" {
  make_checkout
  mkdir -p dest
  printf 'stale\n' > dest/stale.txt
  stage_repo src dest
  [ ! -e dest/stale.txt ]
}

@test "stage_legacy_host_key moves a root-level key pair into etc/ssh" {
  mkdir -p stage
  printf 'PRIV\n' > stage/ssh_host_ed25519_key
  printf 'PUB\n' > stage/ssh_host_ed25519_key.pub
  stage_legacy_host_key stage
  [ ! -e stage/ssh_host_ed25519_key ]
  [ ! -e stage/ssh_host_ed25519_key.pub ]
  [ "$(cat stage/etc/ssh/ssh_host_ed25519_key)" = "PRIV" ]
  [ "$(cat stage/etc/ssh/ssh_host_ed25519_key.pub)" = "PUB" ]
}

@test "stage_legacy_host_key is a no-op without a legacy key" {
  mkdir -p stage/var
  stage_legacy_host_key stage
  [ ! -e stage/etc ]
}

@test "scrub_staging removes the staging tree" {
  mkdir -p stage/var/lib/sops-nix stage/src/repo
  printf 'AGE-SECRET-KEY-PQ-1X\n' > stage/var/lib/sops-nix/key.txt
  printf 'x\n' > stage/src/repo/f
  scrub_staging stage
  [ ! -e stage ]
}

@test "scrub_staging is a no-op on a missing directory" {
  run scrub_staging does-not-exist
  [ "$status" -eq 0 ]
}
