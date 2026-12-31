#!/usr/bin/env bats
# Integration tests for `ft bootstrap-kexec`, with root, the network, nix and the
# launcher mocked. The launcher mock records its arguments instead of kexecing.

load ../helpers/load

setup() {
  setup_mockbin
  export HOME="${BATS_TEST_TMPDIR}/home"
  mkdir -p "$HOME"
  REPO="${BATS_TEST_TMPDIR}/repo"
  init_git_repo "$REPO"
  git -C "$REPO" remote add origin "${BATS_TEST_TMPDIR}/no-such-remote"
  mkdir -p "$REPO/machines/box" "$REPO/var/local"
  printf '/home/other/repo' > "$REPO/var/local/repoPath"
  touch "$REPO/flake.nix"
  cat > "$REPO/machines/box/default.nix" <<'EOF'
{
  ft.diskBtrfs = {
    enable = true;
    device = "/dev/nvme0n1";
    confirmDevice = "";
  };
}
EOF
  git -C "$REPO" add -A
  git -C "$REPO" commit -qm init

  export FT_NM_DIR="${BATS_TEST_TMPDIR}/nm" FT_SYS_NET="${BATS_TEST_TMPDIR}/net"
  mkdir -p "$FT_NM_DIR" "$FT_SYS_NET/wlan0/wireless" "$FT_SYS_NET/eth0"

  export LAUNCHED="${BATS_TEST_TMPDIR}/launched"
  mkdir -p "${BATS_TEST_TMPDIR}/out/bin"
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$@" > "%s"\n' "$LAUNCHED" \
    > "${BATS_TEST_TMPDIR}/out/bin/ft-kexec"
  chmod +x "${BATS_TEST_TMPDIR}/out/bin/ft-kexec"

  mock id 'echo 0'
  mock sleep 'true'
  mock ip 'echo "default via 10.0.0.1 dev eth0"'
  mock findmnt 'echo /dev/nvme0n1p2'
  mock lsblk '
    case "$*" in
      *PKNAME*) echo nvme0n1 ;;
      *) echo "nvme0n1 500G Samsung disk" ;;
    esac'
  mock nix '
    case "$*" in
      *nixos-facter*) for a; do out=$a; done; printf "{\"system\":\"x86_64-linux\"}" > "$out" ;;
      *" build "*) for a; do out=$a; done; ln -sfn "'"${BATS_TEST_TMPDIR}"'/out" "$out" ;;
      *) echo /nix/store/fake.drv ;;
    esac'
}

teardown() { rm -f /var/tmp/box-kexec; }

@test "converts a one-disk machine and leaves the shared repoPath alone" {
  run ft_run "$REPO" bootstrap-kexec box < <(printf '1\ny\nbox\n')
  echo "$output"
  [ "$status" -eq 0 ]
  grep -q 'confirmDevice = "/dev/nvme0n1"' "$REPO/machines/box/default.nix"
  [ "$(cat "$REPO/var/local/repoPath")" = "/home/other/repo" ]
  [ -f "$REPO/machines/box/var/kexec" ]
  # The staged repo handed to the launcher has everything that was committed.
  stage=$(head -1 "$LAUNCHED")
  [ -f "$stage/flake.nix" ]
  [ -f "$stage/machines/box/var/facter.json" ]
  [ -z "$(git -C "$stage" status --porcelain)" ]
}

@test "does nothing without the typed confirmation" {
  run ft_run "$REPO" bootstrap-kexec box < <(printf '1\ny\nno\n')
  [ "$status" -ne 0 ]
  [ ! -e "$LAUNCHED" ]
}

@test "stops when the configuration does not evaluate" {
  mock nix '
    case "$*" in
      *nixos-facter*) for a; do out=$a; done; printf "{}" > "$out" ;;
      *) echo "error: bad config" >&2; exit 1 ;;
    esac'
  run ft_run "$REPO" bootstrap-kexec box < <(printf '1\ny\nbox\n')
  [ "$status" -ne 0 ]
  [ ! -e "$LAUNCHED" ]
}

@test "refuses on Wi-Fi whose password is not saved, before changing anything" {
  mock ip 'echo "default via 10.0.0.1 dev wlan0"'
  mock nmcli 'echo 1111'
  before=$(git -C "$REPO" rev-parse HEAD)
  run ft_run "$REPO" bootstrap-kexec box < <(printf '1\ny\nbox\n')
  [ "$status" -ne 0 ]
  [[ "$output" == *"no password saved"* ]]
  [ "$(git -C "$REPO" rev-parse HEAD)" = "$before" ]
}

@test "carries the active Wi-Fi profile over" {
  mock ip 'echo "default via 10.0.0.1 dev wlan0"'
  mock nmcli 'echo 1111'
  printf '[connection]\nuuid=1111\ntype=wifi\n[wifi-security]\npsk=x\n' > "$FT_NM_DIR/home net.nmconnection"
  run ft_run "$REPO" bootstrap-kexec box < <(printf '1\ny\nbox\n')
  [ "$status" -eq 0 ]
  grep -qxF "$FT_NM_DIR/home net.nmconnection" "$LAUNCHED"
}

@test "refuses to run unprivileged" {
  mock id 'echo 1000'
  run ft_run "$REPO" bootstrap-kexec box
  [ "$status" -ne 0 ]
  [ ! -e "$LAUNCHED" ]
}
