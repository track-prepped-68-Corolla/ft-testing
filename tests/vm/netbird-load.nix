{ inputs, nixpkgs }:
let
  inherit (import ./lib.nix { inherit inputs nixpkgs; }) baseConfig mkTest;
in
{
  # ft.netbird: netbird.service reaches the active state, the daemon answers
  # the CLI and is dialling the configured (self-hosted) management URL rather
  # than NetBird Cloud — the VM has no network, so it stays "Connecting" — the
  # CLI wrapper carries the same URL for `netbird up`, the tray app is on PATH
  # (its default), and wt0 is trusted in the firewall. The daemon reports ML-KEM
  # in strict mode by default and permissive with allowClassical. Enrolment and
  # the key exchange between two peers are not tested.
  vm-netbird-load = mkTest {
    name = "ft-netbird-load";
    nodes.classical = {
      imports = [ baseConfig ];
      ft.netbird = {
        enable = true;
        enableTrayApp = false;
        managementUrl = "https://netbird.example.test:443";
        allowClassical = true;
      };
    };
    nodes.machine =
      { pkgs, ... }:
      {
        imports = [ baseConfig ];
        ft.netbird = {
          enable = true;
          managementUrl = "https://netbird.example.test:443";
        };
        # The default firewall backend (iptables-nft) does not put its query
        # tools on the interactive PATH; install both so the wt0 assertion
        # below can inspect whichever backend is active (as vm-moonlight-load).
        environment.systemPackages = with pkgs; [
          iptables
          nftables
        ];
      };
    testScript = ''
      machine.wait_for_unit("multi-user.target")
      machine.wait_for_unit("netbird.service")
      machine.wait_until_succeeds(
          "netbird status --json | grep -q '\"url\":\"https://netbird.example.test:443\"'",
          timeout=60,
      )
      machine.fail("netbird status --json | grep -q api.netbird.io")
      wrapper = machine.succeed("readlink -f \"$(command -v netbird)\"").strip()
      machine.succeed(f"grep -q 'NB_MANAGEMENT_URL.*netbird.example.test' {wrapper}")
      machine.succeed("command -v netbird-ui")
      machine.succeed("{ iptables-save; nft list ruleset; } 2>/dev/null | grep -qw wt0")

      for node, strict in [(machine, "true"), (classical, "false")]:
          node.wait_for_unit("netbird.service")
          node.wait_until_succeeds(
              f"netbird status --json | grep '\"mlkemEnabled\":true' | grep -q '\"mlkemStrict\":{strict}'",
              timeout=60,
          )
    '';
  };
}
