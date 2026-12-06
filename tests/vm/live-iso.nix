{ inputs, nixpkgs }:
let
  inherit (import ./lib.nix { inherit inputs nixpkgs; }) baseConfig mkTest;
in
{
  # ft.liveIso: the provisioning toolset is on PATH, and `ft` runs in
  # ft.cli.repoFromCwd mode — it finds the consumer repo from the directory it
  # is run in (the clone the MOTD tells you to make), not from ft.repoPath.
  # The node is a normal VM with the module enabled; the ISO image itself is
  # not built here.
  vm-live-iso-cli = mkTest {
    name = "ft-live-iso-cli";
    nodes.machine =
      { ... }:
      {
        imports = [ baseConfig ];
        ft.liveIso.enable = true;
      };
    testScript = ''
      machine.wait_for_unit("multi-user.target")

      for tool in ["ft", "just", "nixos-anywhere", "disko", "nixos-facter"]:
          machine.succeed(f"which {tool}")

      # users.motd is not written to /etc/motd; NixOS passes it to pam_motd
      # in the login PAM stack as motd=<store path>.
      machine.succeed(
          "grep -q 'ft bootstrap-local'"
          " $(grep -o 'motd=[^ ]*' /etc/pam.d/login | head -n1 | cut -d= -f2)"
      )

      # A stand-in consumer repo, as cloned per the MOTD.
      machine.succeed(
          "mkdir -p /root/config/machines/example"
          " && git -C /root/config init -q"
          " && echo '{ outputs = _: { }; }' > /root/config/flake.nix"
      )

      # From a subdirectory, ft resolves the repo's top level and lists the
      # framework recipes.
      recipes = machine.succeed("cd /root/config/machines/example && ft --list")
      assert "bootstrap-local" in recipes, recipes
      overrides = machine.succeed(
          "cd /root/config/machines/example && ft --evaluate _overrides"
      ).strip()
      assert overrides == "/root/config/var/stable-overrides.list", overrides

      # Outside a consumer repo, ft refuses to run.
      machine.succeed("mkdir -p /tmp/norepo")
      err = machine.fail("cd /tmp/norepo && ft 2>&1")
      assert "run ft from inside your consumer repo" in err, err
    '';
  };
}
