# The CIFS shares (modules/nixos/cifs-shares) on a running system: that
# martin can actually mount one. A NixOS test that boots the module in a
# small VM beside a second one serving a share, with a stand-in private
# mounts file (tests/fixtures/mounts-vm.env) naming that share.
#
# tests/cifs_shares.nix checks what the module evaluates to; this is the
# part only a running system can show — an ordinary user's `mount` going
# through the setuid helpers, the credentials file being read, and the share
# coming up as martin's.
#
# Unlike tests/hosts.nix this builds and boots something (it needs KVM), so
# it is run by hand, after a change to the module or to cifs-utils:
#
#   nix build --impure --no-link -L -f tests/cifs_shares_vm.nix
let
  flake = builtins.getFlake (toString ./..);
  system = builtins.currentSystem;
  pkgs = flake.inputs.nixpkgs.legacyPackages.${system};

  privateFile = toString ./fixtures/mounts-vm.env;

  # The fstab entries the module makes of that file, from an evaluation of
  # the module by itself.
  shares = pkgs.lib.filterAttrs (_: fs: fs.fsType == "cifs")
    (flake.inputs.nixpkgs.lib.nixosSystem {
      inherit system;
      modules = [ ../modules/nixos/cifs-shares { cifsShares.envFile = privateFile; } ];
    }).config.fileSystems;

  mountPoint = "/home/martin/mounts/fixture/sh";
  # What the `sh` slot logs in with.
  credentials = "/home/martin/mounts/.smbcred";
in
pkgs.testers.runNixOSTest {
  name = "cifs-shares";

  nodes.server = { ... }: {
    users.users.sharer = { isNormalUser = true; };
    systemd.tmpfiles.rules = [ "d /srv/alpha 0755 sharer users -" ];

    services.samba = {
      enable = true;
      openFirewall = true;
      nmbd.enable = false;
      winbindd.enable = false;
      settings = {
        global."map to guest" = "never";
        alpha = {
          path = "/srv/alpha";
          "read only" = "no";
          "valid users" = "sharer";
        };
      };
    };
  };

  nodes.client = { ... }: {
    imports = [ ../modules/nixos/cifs-shares ];
    cifsShares.envFile = privateFile;

    # A test VM has only the filesystems named under `virtualisation`, which
    # replace every ordinary `fileSystems` entry, so the module's own are
    # handed over as it defines them.
    virtualisation.fileSystems = builtins.mapAttrs
      (_: share: { inherit (share) device fsType options; })
      shares;

    # As on every host: an ordinary user, in the group `users`, whose home
    # directory nobody else can look into.
    users.users.martin = { isNormalUser = true; uid = 1000; };
  };

  testScript = ''
    def martin(command):
        return "su - martin -c '" + command + "'"

    start_all()

    server.wait_for_unit("samba-smbd.service")
    server.wait_for_open_port(445)
    server.succeed("(echo secret; echo secret) | smbpasswd -s -a sharer")

    client.wait_for_unit("multi-user.target")

    with subtest("the mountpoint is there, and nothing has been mounted on it"):
        assert client.succeed("stat -c %U:%G ${mountPoint}").strip() == "martin:users"
        client.fail("mountpoint -q ${mountPoint}")

    # The credentials file is martin's own business: private, and not there
    # until martin puts it there.
    client.succeed(martin("umask 077; printf \"username=sharer\\npassword=secret\\n\" > ${credentials}"))

    with subtest("martin mounts the share without root"):
        client.succeed(martin("mount ${mountPoint}"))
        client.succeed("mountpoint -q ${mountPoint}")

    with subtest("and it is martin's to read and write"):
        client.succeed(martin("echo hello > ${mountPoint}/note"))
        assert client.succeed("stat -c %U:%G ${mountPoint}/note").strip() == "martin:users"
        assert server.succeed("cat /srv/alpha/note").strip() == "hello"

    with subtest("a rebuild, which runs the tmpfiles rules again, leaves the mounted share as it was"):
        before = server.succeed("stat -c %U:%G:%a /srv/alpha")
        client.succeed("systemd-tmpfiles --create")
        assert server.succeed("stat -c %U:%G:%a /srv/alpha") == before

    with subtest("martin unmounts it again"):
        client.succeed(martin("umount ${mountPoint}"))
        client.fail("mountpoint -q ${mountPoint}")
  '';
}
