{ inputs, nixpkgs }:
let
  inherit (import ./lib.nix { inherit inputs nixpkgs; }) baseConfig mkTest;
in
{
  # ft.backup: a run initialises a local restic repository, backs up the
  # configured path minus the exclude, runs the pre-backup hook, and the
  # snapshot restores the original content through the restic-ft wrapper.
  vm-backup-load = mkTest {
    name = "ft-backup-load";
    nodes.machine =
      { ... }:
      {
        imports = [ baseConfig ];
        environment.etc."restic-test-password".text = "test-only-password";
        ft.backup = {
          enable = true;
          repository = "/var/backup/restic";
          passwordFile = "/etc/restic-test-password";
          paths = [ "/srv/data" ];
          exclude = [ "/srv/data/cache" ];
          prepareCommand = ''
            echo dumped > /srv/data/dump.sql
          '';
        };
      };
    testScript = ''
      machine.wait_for_unit("multi-user.target")
      machine.succeed("systemctl list-timers | grep -q restic-backups-ft")

      machine.succeed(
          "mkdir -p /srv/data/config /srv/data/cache",
          "echo keep-me > /srv/data/config/app.ini",
          "echo skip-me > /srv/data/cache/blob",
      )
      machine.succeed("systemctl start restic-backups-ft.service")

      files = machine.succeed("restic-ft ls latest")
      assert "/srv/data/config/app.ini" in files, files
      assert "/srv/data/dump.sql" in files, files
      assert "/srv/data/cache/blob" not in files, files

      machine.succeed("restic-ft restore latest --target /tmp/restore")
      machine.succeed("grep -qx keep-me /tmp/restore/srv/data/config/app.ini")
      machine.succeed("grep -qx dumped /tmp/restore/srv/data/dump.sql")
    '';
  };
}
