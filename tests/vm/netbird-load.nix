{ inputs, nixpkgs }:
let
  inherit (import ./lib.nix { inherit inputs nixpkgs; }) baseConfig mkTest;
in
{
  # ft.netbird: netbird.service reaches the active state and the daemon
  # answers the CLI (NeedsLogin — the VM has no network to enrol with), the
  # CLI carries the configured management/admin URLs, the tray app is on PATH
  # (its default), and wt0 is trusted in the firewall. Enrolment is not
  # tested.
  vm-netbird-load = mkTest {
    name = "ft-netbird-load";
    nodes.machine =
      { ... }:
      {
        imports = [ baseConfig ];
        ft.netbird = {
          enable = true;
          managementUrl = "https://netbird.example.test:443";
          adminUrl = "https://netbird.example.test:443";
        };
      };
    testScript = ''
      machine.wait_for_unit("multi-user.target")
      machine.wait_for_unit("netbird.service")
      machine.wait_until_succeeds("netbird status 2>&1 | grep -q NeedsLogin", timeout=60)
      wrapper = machine.succeed("readlink -f \"$(command -v netbird)\"").strip()
      machine.succeed(f"grep -q 'NB_MANAGEMENT_URL.*netbird.example.test' {wrapper}")
      machine.succeed(f"grep -q 'NB_ADMIN_URL.*netbird.example.test' {wrapper}")
      machine.succeed("command -v netbird-ui")
      machine.succeed("(nft list ruleset 2>/dev/null; iptables-save 2>/dev/null) | grep -q wt0")
    '';
  };
}
