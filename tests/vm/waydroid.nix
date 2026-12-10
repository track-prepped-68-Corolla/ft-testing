{ inputs, nixpkgs }:
let
  inherit (import ./lib.nix { inherit inputs nixpkgs; }) baseConfig mkTest;
in
{
  # ft.waydroid: host-side effects only. Booting Android needs binder in the
  # guest kernel and (for image = "androidtv") a multi-gigabyte image download,
  # so the default "lineage" image is used and the container is never started.
  vm-waydroid-load = mkTest {
    name = "ft-waydroid-load";
    nodes.machine = {
      imports = [ baseConfig ];
      ft.waydroid = {
        enable = true;
        properties."ro.ft.test" = "1";
      };
    };
    testScript = ''
      machine.wait_for_unit("multi-user.target")

      # The cage launcher and waydroid itself are on PATH.
      machine.succeed("command -v ft-waydroid-app")
      machine.succeed("command -v waydroid")

      # ft-waydroid-init is ordered before, and pulled in by, the container.
      machine.succeed(
          "systemctl show -P Before ft-waydroid-init.service | grep -qw waydroid-container.service"
      )
      machine.succeed(
          "systemctl show -P Wants waydroid-container.service | grep -qw ft-waydroid-init.service"
      )

      # With the lineage image and no `waydroid init` yet, the init service
      # succeeds without touching anything (no network download at boot).
      machine.succeed("systemctl start ft-waydroid-init.service")
      machine.succeed(
          "journalctl -u ft-waydroid-init.service | grep -q 'not initialised yet'"
      )
      machine.fail("test -e /var/lib/waydroid/.ft-init-stamp")
    '';
  };
}
