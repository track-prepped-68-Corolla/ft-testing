{ inputs, nixpkgs }:
let
  inherit (import ./lib.nix { inherit inputs nixpkgs; }) baseConfig mkTest;
  fw = inputs.ft-framework;
  mergedInputs = if fw.lib ? mergeInputs then fw.lib.mergeInputs inputs else fw.inputs // inputs;
in
{
  # ft.webapps (Home Manager): generates a desktop-launcher entry plus an
  # isolated profile dir for each configured site. The favicon fetch (curl to
  # a public favicon service) needs real internet access the sandboxed VM
  # doesn't have, so this only asserts the static config-level effects: the
  # desktop entry execs the ft-webapp-<id> launcher, which runs the built
  # chromium with the expected --app=/--user-data-dir arguments, and the icon
  # directory was created by the activation script regardless of whether the
  # fetch itself succeeded.
  vm-webapps-load = mkTest {
    name = "ft-webapps-load";
    nodes.machine =
      { ... }:
      {
        imports = [
          baseConfig
          mergedInputs.home-manager.nixosModules.home-manager
        ];
        home-manager = {
          extraSpecialArgs = {
            inputs = mergedInputs;
          };
          users.admin = {
            imports = [ fw.homeManagerModules.default ];
            ft.core = {
              enable = true;
              stateVersion = "25.05";
            };
            ft.webapps = {
              enable = true;
              apps.example = {
                name = "Example";
                url = "https://example.com/";
              };
            };
            home = {
              username = "admin";
              homeDirectory = "/home/admin";
            };
          };
        };
      };
    testScript = ''
      machine.wait_for_unit("multi-user.target")
      machine.wait_for_unit("home-manager-admin.service")
      desktop_file = "/home/admin/.local/share/applications/example.desktop"
      machine.succeed(f"test -f {desktop_file}")
      # The entry execs the per-app ft-webapp-<id> launcher, which carries the
      # browser command line (so extraArgs with spaces are quoted safely).
      machine.succeed(f"grep -Eq '^Exec=.*/bin/ft-webapp-example' {desktop_file}")
      launcher = machine.succeed(
          f"sed -n 's/^Exec=\\([^ ]*\\).*/\\1/p' {desktop_file}"
      ).strip()
      machine.succeed(f"test -x {launcher}")
      machine.succeed(f"grep -q '/bin/chromium' {launcher}")
      machine.succeed(f"grep -q -- '--app=https://example.com/' {launcher}")
      machine.succeed(
          f"grep -q -- '--user-data-dir=/home/admin/.local/share/ft-webapps/example' {launcher}"
      )
      machine.succeed("test -d /home/admin/.local/share/ft-webapps/icons")
    '';
  };
}
