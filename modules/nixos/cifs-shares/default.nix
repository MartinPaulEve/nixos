# CIFS shares whose addresses and mountpoints are not in this repository.
#
# What is here is only the template: which shares there are (as slots, by
# short name), the credentials file each one logs in with and the protocol
# version it speaks. Where a share lives (host/share) and where it is mounted
# come from a file on the machine itself, outside this repository and never
# committed to it:
#
#   ~/.config/nixos/mounts.env        (see mounts.env.example beside this file)
#
#   LG1_SHARE=192.0.2.11/share-two      host/share, without the leading //
#   LG1_MOUNTPOINT=/home/martin/mounts/shares/lg1
#
# The two are merged when the system is built, and the result is a set of
# ordinary /etc/fstab entries. Two things follow from that:
#
#   - The build has to be allowed to read a file outside the flake, which a
#     flake build ordinarily is not: `nixos-rebuild --impure`. The build
#     scripts (scripts/build_*.sh, scripts/install.sh) pass it. Without it
#     the file is invisible, and the system builds as if it were missing.
#   - The addresses do end up on the machine, in the /etc/fstab of the built
#     system in the Nix store — readable by its users, as any fstab is. They
#     are kept out of the repository, not hidden from the machine.
#
# A machine with no file, or a file that leaves slots out, still builds: it
# gets the shares its file describes, and a warning naming the rest. Leaving
# a slot out is therefore also how one machine does without a share.
#
# None of them mounts on its own (noauto): nothing waits for a server at
# boot or at login. `user` lets martin mount and unmount one without sudo:
#
#   mount ~/mounts/shares/lg1
#   umount ~/mounts/shares/lg1
#
# These are fstab entries where the sshfs mounts (home/martin/mounts.nix) are
# deliberately not, because what ruled it out there does not apply: a share
# logs in with a credentials file, not with a key held by the SSH agent of
# martin's desktop session, so it makes no difference that the mount helper
# runs outside that session.
{ config, lib, pkgs, ... }:

let
  shares = import ./lib.nix { inherit lib; };

  home = "/home/martin";

  # Each share logs in with a credentials file of its own, named after its
  # slot (~/mounts/.lg1cred for lg1). The files are martin's own, kept in
  # ~/mounts and likewise never in this repository: `username=` and
  # `password=` lines, mode 600. They are read when a share is mounted, not
  # when the system is built, so changing one needs no rebuild.
  credentialsFor = slot: "${home}/mounts/.${slot}cred";
  slots = {
    sh = { credentials = credentialsFor "sh"; vers = "3.0"; };
    lg1 = { credentials = credentialsFor "lg1"; vers = "3.0"; };
    lg2 = { credentials = credentialsFor "lg2"; vers = "3.0"; };
    ia = { credentials = credentialsFor "ia"; vers = "2.0"; };
  };

  file = config.cifsShares.envFile;
  # False for a file that is not there, and for any file at all in a build
  # that may not look outside the flake.
  found = builtins.pathExists file;
  resolved = shares.resolve {
    inherit slots;
    env = if found then shares.parseEnv (builtins.readFile file) else { };
  };

  # A mountpoint, preceded by every directory on the way down to it from
  # martin's home directory, so that those are martin's too rather than
  # root's. Outside the home directory only the mountpoint itself is listed.
  withParents = mountPoint:
    if !(lib.hasPrefix "${home}/" mountPoint) then [ mountPoint ]
    else
      let
        parts = builtins.filter (part: part != "")
          (lib.splitString "/" (lib.removePrefix "${home}/" mountPoint));
      in
      lib.genList
        (n: "${home}/${lib.concatStringsSep "/" (lib.take (n + 1) parts)}")
        (builtins.length parts);

  mountPoints = lib.mapAttrsToList (_: mount: mount.mountPoint) resolved.mounts;

  # mount.cifs built against libcap-ng, where nixpkgs builds it against
  # libcap. The program has a separate implementation of its privilege
  # handling for each library, and the libcap one cannot do a `user` mount
  # that names a credentials file: it strips an ordinary user's process of
  # every capability and then asks for one back in order to read the file.
  # That request is refused, and the mount stops with
  #
  #   Unable to set current process capabilities: Operation not permitted
  #   error 2 (No such file or directory) opening credential file ...
  #
  # (the second line is the first one's exit status printed as if it were an
  # errno: the file is there). The libcap-ng implementation keeps that one
  # capability back for exactly this purpose, and is the one other
  # distributions ship. tests/cifs_shares_vm.nix mounts a share this way.
  mountHelper = pkgs.cifs-utils.overrideAttrs (old: {
    buildInputs = old.buildInputs ++ [ pkgs.libcap_ng ];
  });
in
{
  options.cifsShares.envFile = lib.mkOption {
    type = lib.types.str;
    default = "${home}/.config/nixos/mounts.env";
    description = ''
      The machine's private mounts file: KEY=VALUE lines giving, for each
      share this machine should have, where it lives (<SLOT>_SHARE, as
      host/share) and where it is mounted (<SLOT>_MOUNTPOINT). It is read
      when the system is built, which needs `nixos-rebuild --impure`.
    '';
  };

  config = {
    fileSystems = lib.mapAttrs'
      (slot: mount: lib.nameValuePair mount.mountPoint {
        inherit (mount) device;
        fsType = "cifs";
        options = [
          "noauto"
          "user"
          "credentials=${slots.${slot}.credentials}"
          "vers=${slots.${slot}.vers}"
          # By name: martin's files, in martin's group, on every machine.
          "uid=martin"
          "gid=users"
        ];
      })
      resolved.mounts;

    # mount(8) gives up root before it runs a filesystem's own helper for
    # an ordinary user, so the helper has to be setuid in its own right to
    # carry out a `user` mount. It checks fstab for that option itself.
    security.wrappers."mount.cifs" = lib.mkIf (resolved.mounts != { }) {
      program = "mount.cifs";
      source = "${lib.getBin mountHelper}/bin/mount.cifs";
      owner = "root";
      group = "root";
      setuid = true;
    };

    # Nothing creates a mountpoint for a mount an ordinary user makes, so
    # the directories are made at boot, as for the sshfs mounts
    # (modules/nixos/mounts.nix). The owner, group and mode are the ones a
    # mounted share shows (uid and gid above, and the 0755 mount.cifs gives
    # directories), so that when these rules run again during a rebuild,
    # with a share mounted, they find nothing to change on it.
    systemd.tmpfiles.rules = map (dir: "d ${dir} 0755 martin users -")
      (lib.unique (lib.concatMap withParents mountPoints));

    warnings =
      lib.optional (!found) ''
        cifsShares: ${file} was not found, so this system has no CIFS shares.
        It is read only by a build run with --impure (the build scripts pass
        it); see modules/nixos/cifs-shares/default.nix.
      ''
      ++ lib.optional (found && resolved.missing != [ ]) ''
        cifsShares: ${file} does not describe ${lib.concatStringsSep ", " resolved.missing},
        so this system does not have ${if builtins.length resolved.missing == 1 then "that share" else "those shares"}.
        Each needs a <SLOT>_SHARE and a <SLOT>_MOUNTPOINT line.
      '';
  };
}
