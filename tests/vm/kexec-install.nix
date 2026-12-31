{ inputs, nixpkgs }:
let
  inherit (import ./lib.nix { inherit inputs nixpkgs; }) baseConfig mkTest;
  launcher = inputs.self.packages.x86_64-linux.example-kexec;
in
{
  # The whole destructive half of `ft bootstrap-kexec`, for real: a running VM
  # kexecs into machines/example's installer, which wipes the VM's own disk and
  # installs the core system, and the VM then boots that core from disk.
  #
  # The last step, the core building the full configuration, needs the network
  # and is out of scope in the sandbox: the test ends when the core starts it.
  # The recipe around the launcher is covered by
  # tests/shell/integration/bootstrap-kexec.bats.
  vm-kexec-install = mkTest {
    name = "ft-kexec-install";
    nodes.machine = {
      imports = [ baseConfig ];
      environment.systemPackages = [ launcher ];
      # Paths used only in the testScript aren't visible inside the VM.
      environment.etc.test-repo.source = inputs.self;
      # Boot from the disk through UEFI: with the test driver's usual direct
      # kernel boot, the reboot would bring the old system back.
      virtualisation = {
        useBootLoader = true;
        useEFIBoot = true;
        memorySize = 6144;
        diskSize = 20480;
        cores = 4;
      };
      boot.loader.systemd-boot.enable = true;
    };
    testScript = ''
      machine.start(allow_reboot=True)
      machine.wait_for_unit("multi-user.target")

      # machines/example installs to /dev/vda, which is this VM's own disk.
      machine.succeed("test -b /dev/vda")
      machine.succeed("command -v ft-kexec")
      machine.succeed("mkdir -p /root/stage && cp -rL /etc/test-repo /root/stage/repo")
      machine.succeed(
          "printf '[connection]\\nuuid=1\\ntype=wifi\\n' > '/root/my net.nmconnection'"
      )
      machine.execute(
          "ft-kexec /root/stage/repo '/root/my net.nmconnection' >&2", check_output=False
      )

      # Milestones the installer and the core write to the kernel log. The old
      # system's shell is gone, so the console is the only way to follow.
      machine.wait_for_console_text("ft-kexec: formatting the disk for example")
      machine.wait_for_console_text("ft-kexec: core system installed, rebooting")
      machine.wait_for_console_text("ft-kexec: core system is up, building example")

      # Otherwise the driver ends by running `sync` in the old system's shell.
      machine.crash()
    '';
  };
}
