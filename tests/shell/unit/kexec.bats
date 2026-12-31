#!/usr/bin/env bats
# Unit tests for scripts/lib/kexec.sh (ft bootstrap-kexec's network checks).

load ../helpers/load

setup() {
  setup_mockbin
  # shellcheck source=/dev/null
  source "${LIB_DIR}/kexec.sh"
  D="${BATS_TEST_TMPDIR}/nm"
  mkdir -p "$D"
  printf '[connection]\nuuid=1111\ntype=wifi\n[wifi-security]\nkey-mgmt=wpa-psk\npsk=secret\n' > "$D/home.nmconnection"
  printf '[connection]\nuuid=2222\ntype=wifi\n[wifi-security]\nkey-mgmt=wpa-psk\npsk-flags=1\n' > "$D/wallet.nmconnection"
  printf '[connection]\nuuid=3333\ntype=wifi\n' > "$D/open.nmconnection"
  printf '[connection]\nuuid=4444\ntype=ethernet\n' > "$D/wired.nmconnection"
}

@test "nm_wifi_profiles keeps saved and open networks, drops wallet-only and wired" {
  run nm_wifi_profiles "$D"
  [ "$status" -eq 0 ]
  [ "$output" = "$D/home.nmconnection"$'\n'"$D/open.nmconnection" ]
}

@test "nm_wifi_profiles is empty, not an error, without a profile directory" {
  run nm_wifi_profiles "${BATS_TEST_TMPDIR}/none"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "default_route_dev reads the interface" {
  mock ip 'echo "default via 192.168.1.1 dev wlp3s0 proto dhcp metric 600"'
  [ "$(default_route_dev)" = "wlp3s0" ]
}

@test "is_wifi_dev looks for the wireless directory" {
  mkdir -p "${BATS_TEST_TMPDIR}/net/wlp3s0/wireless" "${BATS_TEST_TMPDIR}/net/eth0"
  is_wifi_dev wlp3s0 "${BATS_TEST_TMPDIR}/net"
  run is_wifi_dev eth0 "${BATS_TEST_TMPDIR}/net"
  [ "$status" -ne 0 ]
  run is_wifi_dev "" "${BATS_TEST_TMPDIR}/net"
  [ "$status" -ne 0 ]
}

@test "nm_active_profile_in matches the active connection only" {
  mock nmcli 'echo 1111'
  nm_active_profile_in wlp3s0 "$D/home.nmconnection" "$D/open.nmconnection"
  run nm_active_profile_in wlp3s0 "$D/open.nmconnection"
  [ "$status" -ne 0 ]
  run nm_active_profile_in wlp3s0
  [ "$status" -ne 0 ]
}
