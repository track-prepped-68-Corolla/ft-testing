#!/usr/bin/env bats
# Unit tests for scripts/lib/komodo.sh — the Komodo resource-sync generator.

load ../helpers/load

setup() {
  source "${LIB_DIR}/komodo.sh"
  cd "${BATS_TEST_TMPDIR}"
}

@test "komodo_git_slug parses ssh and https, stripping .git" {
  [ "$(komodo_git_slug 'git@github.com:owner/repo.git')" = "owner/repo" ]
  [ "$(komodo_git_slug 'https://github.com/owner/repo.git')" = "owner/repo" ]
  [ "$(komodo_git_slug 'https://github.com/owner/repo')" = "owner/repo" ]
}

@test "komodo_git_host parses ssh and https" {
  [ "$(komodo_git_host 'git@github.com:owner/repo.git')" = "github.com" ]
  [ "$(komodo_git_host 'https://gitlab.example.com/owner/repo')" = "gitlab.example.com" ]
}

@test "komodo_stack_name strips directory and extension" {
  [ "$(komodo_stack_name 'containers/media.yaml')" = "media" ]
  [ "$(komodo_stack_name '/abs/homeAutomation.yml')" = "homeAutomation" ]
}

@test "komodo_generate emits a resource_sync header and a stack per compose file" {
  mkdir -p containers/config
  printf 'services: {}\n' > containers/media.yaml
  printf 'services: {}\n' > containers/observability.yaml
  printf 'ignored\n' > containers/config/prometheus.yml

  run komodo_generate containers "ft-home-stacks" "containers/komodo-sync.toml" \
    "Local" "github.com" "acct" "owner/ft-home" "main"
  [ "$status" -eq 0 ]

  # Self-managing sync header.
  [[ "$output" == *'[[resource_sync]]'* ]]
  [[ "$output" == *'name = "ft-home-stacks"'* ]]
  [[ "$output" == *'resource_path = ["containers/komodo-sync.toml"]'* ]]

  # One stack per top-level compose file; the config/ subdirectory is ignored.
  [ "$(printf '%s\n' "$output" | grep -c '^\[\[stack\]\]')" -eq 2 ]
  [[ "$output" == *'name = "media"'* ]]
  [[ "$output" == *'name = "observability"'* ]]
  [[ "$output" != *"prometheus"* ]]

  # Git-backed stack fields.
  [[ "$output" == *'file_paths = ["containers/media.yaml"]'* ]]
  [[ "$output" == *'repo = "owner/ft-home"'* ]]
  [[ "$output" == *'server = "Local"'* ]]
  [[ "$output" == *'deploy = true'* ]]
}

@test "komodo_generate embeds a sibling .env as the stack environment" {
  mkdir -p containers
  printf 'services: {}\n' > containers/media.yaml
  printf 'PUID=1000\nTOKEN=[[TOKEN]]\n' > containers/media.env

  run komodo_generate containers "s" "p.toml" "Local" "github.com" "acct" "o/r" "main"
  [ "$status" -eq 0 ]
  [[ "$output" == *'environment = """'* ]]
  [[ "$output" == *'PUID=1000'* ]]
  [[ "$output" == *'TOKEN=[[TOKEN]]'* ]]
}

@test "komodo_generate appends a sibling .stack.toml to the stack config" {
  mkdir -p containers
  printf 'services: {}\n' > containers/media.yaml
  printf 'X=1\n' > containers/media.env
  printf 'destroy_before_deploy = true\n' > containers/media.stack.toml
  printf 'services: {}\n' > containers/other.yaml

  run komodo_generate containers "s" "p.toml" "Local" "github.com" "acct" "o/r" "main"
  [ "$status" -eq 0 ]
  # Exactly once, inside media's block (after its environment), not other's.
  [ "$(printf '%s\n' "$output" | grep -c '^destroy_before_deploy = true$')" -eq 1 ]
  media=$(printf '%s\n' "$output" | sed -n '/^name = "media"$/,/^\[\[stack\]\]$/p')
  [[ "$media" == *$'"""\ndestroy_before_deploy = true'* ]]
  # A .stack.toml is not mistaken for a compose file.
  [ "$(printf '%s\n' "$output" | grep -c '^\[\[stack\]\]')" -eq 2 ]
}

@test "komodo_generate adds nothing without a .stack.toml" {
  mkdir -p containers
  printf 'services: {}\n' > containers/media.yaml

  run komodo_generate containers "s" "p.toml" "Local" "github.com" "acct" "o/r" "main"
  [ "$status" -eq 0 ]
  [[ "$output" != *"destroy_before_deploy"* ]]
  [ "$(printf '%s\n' "$output" | tail -n1)" = 'file_paths = ["containers/media.yaml"]' ]
}

@test "komodo_generate omits git_account when empty (public repo)" {
  mkdir -p containers
  printf 'services: {}\n' > containers/x.yaml

  run komodo_generate containers "s" "p.toml" "Local" "github.com" "" "o/r" "main"
  [ "$status" -eq 0 ]
  [[ "$output" != *"git_account"* ]]
}

@test "komodo_generate on an empty containers dir emits only the header" {
  mkdir -p containers

  run komodo_generate containers "s" "p.toml" "Local" "github.com" "acct" "o/r" "main"
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | grep -c '^\[\[stack\]\]')" -eq 0 ]
  [[ "$output" == *'[[resource_sync]]'* ]]
}

@test "komodo_normalize_dir strips trailing slashes only" {
  [ "$(komodo_normalize_dir 'containers/')" = "containers" ]
  [ "$(komodo_normalize_dir 'containers/lyra//')" = "containers/lyra" ]
  [ "$(komodo_normalize_dir 'containers/lyra')" = "containers/lyra" ]
  [ "$(komodo_normalize_dir '/')" = "/" ]
}

@test "komodo_sync_name keeps <repo>-stacks for the default containers dir" {
  [ "$(komodo_sync_name 'owner/ft-home' 'containers')" = "ft-home-stacks" ]
  [ "$(komodo_sync_name 'owner/ft-home' 'containers/')" = "ft-home-stacks" ]
}

@test "komodo_sync_name adds the directory basename for any other dir" {
  [ "$(komodo_sync_name 'owner/ft-home' 'containers/lyra')" = "ft-home-lyra-stacks" ]
  [ "$(komodo_sync_name 'owner/ft-home' 'containers/lyra/')" = "ft-home-lyra-stacks" ]
  [ "$(komodo_sync_name 'owner/ft-home' 'stacks')" = "ft-home-stacks-stacks" ]
}

@test "komodo_generate on a subdirectory reads only its own compose files" {
  mkdir -p containers/lyra
  printf 'services: {}\n' > containers/media.yaml
  printf 'services: {}\n' > containers/lyra/media.yaml
  printf 'MEDIA_ROOT=/mnt/media\n' > containers/lyra/media.env

  run komodo_generate containers/lyra "ft-home-lyra-stacks" "containers/lyra/komodo-sync.toml" \
    "Local" "github.com" "" "owner/ft-home" "main"
  [ "$status" -eq 0 ]
  [[ "$output" == *'name = "ft-home-lyra-stacks"'* ]]
  [[ "$output" == *'resource_path = ["containers/lyra/komodo-sync.toml"]'* ]]
  [ "$(printf '%s\n' "$output" | grep -c '^\[\[stack\]\]')" -eq 1 ]
  [[ "$output" == *'file_paths = ["containers/lyra/media.yaml"]'* ]]
  [[ "$output" == *'MEDIA_ROOT=/mnt/media'* ]]
  # The banner names the directory and how to regenerate it.
  [[ "$output" == *'from containers/lyra/*.yaml'* ]]
  [[ "$output" == *'Re-run `ft komodo-sync lyra`'* ]]
}

@test "komodo_generate on the default dir ignores its subdirectories' compose files" {
  mkdir -p containers/lyra
  printf 'services: {}\n' > containers/media.yaml
  printf 'services: {}\n' > containers/lyra/romm.yaml

  run komodo_generate containers "ft-home-stacks" "containers/komodo-sync.toml" \
    "Local" "github.com" "" "owner/ft-home" "main"
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | grep -c '^\[\[stack\]\]')" -eq 1 ]
  [[ "$output" != *"romm"* ]]
  # Unchanged banner for the default directory.
  [[ "$output" == *'from containers/*.yaml'* ]]
  [[ "$output" == *'Re-run `ft komodo-sync`'* ]]
}

@test "komodo_target_dir maps a host to containers/<host>" {
  [ "$(komodo_target_dir lyra containers)" = "containers/lyra" ]
  # A host wins over the FT_KOMODO_DIR default.
  [ "$(komodo_target_dir lyra elsewhere)" = "containers/lyra" ]
}

@test "komodo_target_dir falls back to the default directory without a host" {
  [ "$(komodo_target_dir '' containers)" = "containers" ]
  [ "$(komodo_target_dir '' 'stacks/strix/')" = "stacks/strix" ]
}

@test "komodo_target_dir rejects a host that is not a single folder name" {
  run komodo_target_dir 'a/b' containers
  [ "$status" -ne 0 ]
  [[ "$output" == *"must be a folder name"* ]]
  run komodo_target_dir '..' containers
  [ "$status" -ne 0 ]
}

@test "komodo_generate banner falls back to FT_KOMODO_DIR outside containers/" {
  mkdir -p stacks/strix
  printf 'services: {}\n' > stacks/strix/media.yaml

  run komodo_generate stacks/strix "s" "stacks/strix/komodo-sync.toml" \
    "Local" "github.com" "" "o/r" "main"
  [ "$status" -eq 0 ]
  [[ "$output" == *'FT_KOMODO_DIR=stacks/strix ft komodo-sync'* ]]
}
