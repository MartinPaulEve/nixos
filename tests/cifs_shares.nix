# Checks for the CIFS shares whose addresses and mountpoints come from a
# file outside this repository (modules/nixos/cifs-shares).
#
# Part of tests/hosts.nix, so scripts/check_hosts.sh runs them. No check
# reads the machine's own private file: each host is re-evaluated against a
# stand-in under tests/fixtures, whose addresses are made up, so the results
# are the same on every machine and say nothing about any real share.
{ flake, lib }:

let
  shares = import ../modules/nixos/cifs-shares/lib.nix { inherit lib; };

  # A check that cannot be evaluated has failed, not stopped the run.
  holds = e: let r = builtins.tryEval e; in r.success && r.value;
  fails = e: !(builtins.tryEval (builtins.deepSeq e e)).success;

  # A host as it would be built on a machine with this private file.
  withFile = file: host:
    (host.extendModules { modules = [{ cifsShares.envFile = toString file; }]; }).config;

  # What tests/fixtures/mounts.env describes, with the options each share
  # has in this repository.
  mountsDir = "/home/martin/mounts";
  expected = {
    "${mountsDir}/fixture/sh" = { device = "//192.0.2.10/alpha"; credentials = ".smbcred"; vers = "3.0"; };
    "${mountsDir}/fixture/lg1" = { device = "//192.0.2.11/beta"; credentials = ".smbcred19"; vers = "3.0"; };
    "${mountsDir}/fixture/lg2" = { device = "//192.0.2.10/gamma"; credentials = ".smbcred"; vers = "3.0"; };
    "${mountsDir}/fixture/ia" = { device = "//192.0.2.12/delta"; credentials = ".smbcred19"; vers = "2.0"; };
  };

  cifsMounts = cfg: lib.filterAttrs (_: fs: fs.fsType == "cifs") cfg.fileSystems;
  everyShare = cfg: pred: builtins.all
    (mp: cfg.fileSystems ? ${mp} && pred cfg.fileSystems.${mp} expected.${mp})
    (builtins.attrNames expected);
  has = option: fs: builtins.elem option fs.options;

  slots = { one = { }; two = { }; };
  accepted = !(fails (shares.resolve {
    inherit slots;
    env = { ONE_SHARE = "192.0.2.1/x"; ONE_MOUNTPOINT = "/mnt/x"; };
  }));

  libChecks = {
    shares-file-keys-and-values = shares.parseEnv "A=1\nB_C=two/three\n"
      == { A = "1"; B_C = "two/three"; };
    shares-file-comments-and-blank-lines-ignored =
      shares.parseEnv "# a comment\n\nA=1\n   \n  # indented comment\n" == { A = "1"; };
    shares-file-spaces-and-quotes-trimmed =
      shares.parseEnv "A = 1 \nB=\"two\"\nC='three'\r\n" == { A = "1"; B = "two"; C = "three"; };
    shares-file-value-may-contain-equals = shares.parseEnv "A=b=c\n" == { A = "b=c"; };
    shares-file-empty-is-no-shares = shares.parseEnv "" == { };

    share-filled-in-from-file =
      (shares.resolve {
        inherit slots;
        env = {
          ONE_SHARE = "192.0.2.1/x";
          ONE_MOUNTPOINT = "/mnt/x";
          TWO_SHARE = "192.0.2.2/y";
          TWO_MOUNTPOINT = "/mnt/y";
        };
      }) == {
        mounts = {
          one = { device = "//192.0.2.1/x"; mountPoint = "/mnt/x"; };
          two = { device = "//192.0.2.2/y"; mountPoint = "/mnt/y"; };
        };
        missing = [ ];
      };
    # A share the file does not describe in full is left out, and named.
    share-left-out-of-file-is-not-mounted =
      (shares.resolve {
        inherit slots;
        env = { ONE_SHARE = "192.0.2.1/x"; ONE_MOUNTPOINT = "/mnt/x"; TWO_SHARE = "192.0.2.2/y"; };
      }) == {
        mounts = { one = { device = "//192.0.2.1/x"; mountPoint = "/mnt/x"; }; };
        missing = [ "two" ];
      };
    # Refused outright, where a well-formed file is accepted.
    share-mountpoint-must-be-absolute = accepted && fails (shares.resolve {
      inherit slots;
      env = { ONE_SHARE = "192.0.2.1/x"; ONE_MOUNTPOINT = "mnt/x"; };
    });
    share-address-must-not-be-empty = accepted && fails (shares.resolve {
      inherit slots;
      env = { ONE_SHARE = ""; ONE_MOUNTPOINT = "/mnt/x"; };
    });
  };

  hostChecks = host:
    let cfg = withFile ./fixtures/mounts.env host; in
    {
      # Every share in the file is an fstab entry, and nothing else is.
      shares-in-fstab =
        everyShare cfg (fs: want: fs.fsType == "cifs" && fs.device == want.device)
        && builtins.attrNames (cifsMounts cfg) == builtins.attrNames expected;
      shares-never-mount-on-their-own = everyShare cfg (fs: _:
        has "noauto" fs
        && !(has "auto" fs)
        && !(builtins.any (lib.hasPrefix "x-systemd.automount") fs.options));
      # `user` lets martin mount one; mount(8) then runs mount.cifs as
      # martin, which is why that has to be setuid.
      shares-mount-without-root = everyShare cfg (fs: _: has "user" fs)
        && cfg.security.wrappers."mount.cifs".setuid
        && cfg.security.wrappers."mount.cifs".owner == "root";
      shares-keep-their-credentials-and-dialect = everyShare cfg (fs: want:
        has "credentials=${mountsDir}/${want.credentials}" fs && has "vers=${want.vers}" fs);
      shares-belong-to-martin = everyShare cfg (fs: _: has "uid=martin" fs && has "gid=users" fs);
      # The directories are there to mount into, and martin's — the one that
      # holds them included.
      share-mountpoints-created = builtins.all
        (dir: builtins.elem "d ${dir} 0755 martin users -" cfg.systemd.tmpfiles.rules)
        (builtins.attrNames expected ++ [ "${mountsDir}/fixture" ]);
    };

  # A machine with no private file still builds: it has no shares, and says so.
  missingFileChecks =
    let cfg = withFile "/nonexistent/mounts.env" flake.nixosConfigurations.nixos; in
    {
      shares-absent-without-the-file = cifsMounts cfg == { };
      shares-absence-is-warned-about =
        builtins.any (lib.hasInfix "/nonexistent/mounts.env") cfg.warnings;
    };

  # A machine can leave shares out of its file.
  partialFileChecks =
    let cfg = withFile ./fixtures/mounts-partial.env flake.nixosConfigurations.nixos; in
    {
      shares-partial-file-mounts-what-it-names =
        builtins.attrNames (cifsMounts cfg) == [ "${mountsDir}/fixture/sh" ];
      shares-partial-file-names-what-it-leaves-out = builtins.any
        (w: builtins.all (slot: lib.hasInfix slot w) [ "ia" "lg1" "lg2" ])
        cfg.warnings;
    };
in
lib.mapAttrs (_: holds) (libChecks // missingFileChecks // partialFileChecks)
// lib.concatMapAttrs
  (name: host: lib.mapAttrs' (check: value: lib.nameValuePair "${name}: ${check}" (holds value))
    (hostChecks host))
  flake.nixosConfigurations
