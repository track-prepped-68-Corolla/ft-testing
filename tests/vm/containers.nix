{ inputs, nixpkgs }:
let
  inherit (import ./lib.nix { inherit inputs nixpkgs; }) baseConfig mkTest;
in
{
  # ft.containers (rootless podman — the default cell): the dedicated service
  # account exists, the genuine docker-compose binary is on PATH (not
  # podman-compose), DOCKER_HOST is wired to the rootless podman socket, and
  # that socket actually answers the Docker API (which is what ft.komodo needs).
  vm-containers-rootless-podman = mkTest {
    name = "ft-containers-rootless-podman";
    nodes.machine =
      { ... }:
      {
        imports = [ baseConfig ];
        ft.containers.enable = true;
        # runtime = "podman" and rootless = true are the defaults; stated
        # explicitly for clarity about which cell this test exercises.
        ft.containers.runtime = "podman";
        ft.containers.rootless = true;
      };
    testScript = ''
      machine.wait_for_unit("multi-user.target")
      # Dedicated rootless service account and group.
      machine.succeed("id podman")
      machine.succeed("getent group podman")
      # The genuine Docker Compose v2 binary, not podman-compose.
      machine.succeed("docker-compose version")
      # DOCKER_HOST is exported to login shells, pointing at the rootless socket.
      machine.succeed("bash -lc 'echo $DOCKER_HOST' | grep -q 'run/user/2000/podman/podman.sock'")
      # The lingering account's user manager loads podman's user units (a
      # duplicate unit definition once left podman.service unloadable) and
      # listens on the socket.
      machine.wait_for_unit("user@2000.service")
      machine.wait_for_unit("podman.socket", "podman")
      machine.wait_until_succeeds("test -S /run/user/2000/podman/podman.sock")
      # A Docker-API request socket-activates podman.service and gets an answer.
      machine.succeed("DOCKER_HOST=unix:///run/user/2000/podman/podman.sock docker-compose ls")
    '';
  };
}
