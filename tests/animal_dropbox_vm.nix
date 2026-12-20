# The Dropbox client on animal (hosts/animal/dropbox.nix) on a running
# system: when it starts, and when it must not. Its folder is the copy on the
# central home volume (hosts/animal/central-home.nix), reached through the
# link at ~/Dropbox. Started with that folder anywhere else — the volume not
# mounted, the link not made — the client would either find its folder gone
# or set about fetching all of it again into the home directory.
#
# A NixOS test that boots a small VM with both modules in it, a blank second
# disk standing in for the volume, and a stand-in for the client itself: the
# real one is fetched from Dropbox when first run and needs an account. What
# is tried is the unit around it, which is the part this repository wrote.
#
# Unlike tests/hosts.nix this builds and boots something (it needs KVM), so
# it is run by hand, after a change to either module:
#
#   nix build --impure --no-link -L -f tests/animal_dropbox_vm.nix
#
# What it cannot try is the client: signing in, the tray icon, and how it
# takes to a folder that is already full.
let
  flake = builtins.getFlake (toString ./..);
  system = builtins.currentSystem;
  pkgs = import flake.inputs.nixpkgs {
    inherit system;
    overlays = [
      # The stand-in: a client that does nothing but stay up.
      (final: prev: {
        dropbox = prev.writeShellScriptBin "dropbox" ''
          exec ${prev.coreutils}/bin/sleep infinity
        '';
      })
    ];
  };

  volume = "/home/martin/mounts/central_home";
  onVolume = "${volume}/martin/Dropbox";
  link = "/home/martin/Dropbox";
in
pkgs.testers.runNixOSTest {
  name = "animal-dropbox";

  nodes.machine = { ... }: {
    imports = [
      flake.inputs.home-manager.nixosModules.home-manager
      ../hosts/animal/central-home.nix
      ../hosts/animal/dropbox.nix
    ];

    users.users.martin = {
      isNormalUser = true;
      uid = 1000;
    };
    home-manager.useGlobalPkgs = true;
    home-manager.users.martin.home.stateVersion = "26.05";

    # The volume. A test VM mounts only its own disks, so the mount declared
    # in central-home.nix is not made: the script below mounts this one
    # there when the story calls for it.
    virtualisation.emptyDiskImages = [ 64 ];
  };

  testScript = ''
    def user(command):
        return f"systemctl --user --machine=martin@.host {command}"

    def as_martin(command):
        return f"su - martin -c '{command}'"

    def ask_for_the_client():
        # Asking is always allowed; whether anything starts is the question.
        machine.succeed(user("start dropbox.service"))

    def client_is_down():
        machine.fail(user("is-active dropbox.service"))

    machine.wait_for_unit("multi-user.target")
    machine.wait_for_unit("home-manager-martin.service")
    machine.succeed("loginctl enable-linger martin")
    machine.wait_until_succeeds(user("is-active default.target"))

    with subtest("the client stays down while the volume is not mounted"):
        ask_for_the_client()
        client_is_down()
        machine.fail("test -e ${link} || test -L ${link}")

    with subtest("nor does it start on a volume with no Dropbox folder"):
        machine.succeed(
            "mkfs.ext4 -q /dev/vdb",
            "mkdir -p ${volume}",
            "mount /dev/vdb ${volume}",
            "mkdir -p ${volume}/martin/Documents ${volume}/martin/Music ${volume}/martin/Pictures",
            "chown -R martin:users ${volume}/martin /home/martin/mounts",
        )
        # A link left over from somewhere else is not the folder either.
        machine.succeed(as_martin("mkdir /home/martin/elsewhere && ln -s /home/martin/elsewhere ${link}"))
        ask_for_the_client()
        client_is_down()
        machine.succeed(as_martin("rm ${link}"))

    with subtest("nor while ~/Dropbox is a folder with files of its own"):
        machine.succeed(as_martin("mkdir ${onVolume} && touch ${onVolume}/on-the-volume"))
        machine.succeed(as_martin("mkdir ${link} && touch ${link}/local"))
        ask_for_the_client()
        client_is_down()
        # Neither folder was touched.
        assert machine.succeed("ls -A ${link}").split() == ["local"]
        assert machine.succeed("ls -A ${onVolume}").split() == ["on-the-volume"]

    with subtest("asked for, it links ~/Dropbox to the volume's copy and runs on that"):
        machine.succeed(as_martin("rm ${link}/local"))
        ask_for_the_client()
        machine.wait_until_succeeds(user("is-active dropbox.service"))
        assert machine.succeed("readlink ${link}").strip() == "${onVolume}"
        machine.succeed(as_martin("test -e ${link}/on-the-volume"))

    with subtest("and does not start again once the volume has gone"):
        machine.succeed(user("stop dropbox.service"))
        machine.succeed("umount ${volume}")
        ask_for_the_client()
        client_is_down()

    with subtest("not even if a folder of the same name is there in its place"):
        # What is under an unmounted mountpoint is the system drive: a
        # Dropbox folder there is not the copy, whatever ~/Dropbox says.
        machine.succeed(
            "mkdir -p ${onVolume}",
            "chown -R martin:users ${volume}",
        )
        machine.succeed(as_martin("test -d ${link}/"))
        ask_for_the_client()
        client_is_down()
  '';
}
