# Checks for the NAS boxes (home/martin/nas.nix): that every host has the
# devices file where the program looks for it, the program itself, and the
# three fish functions that run it.
#
# Part of tests/hosts.nix, so scripts/check_hosts.sh runs them. What the
# program does is tested in its own right: tests/nas_test.sh.
{ flake, lib }:

let
  # A check that cannot be evaluated has failed, not stopped the run.
  holds = e: let r = builtins.tryEval e; in r.success && r.value;

  # A home file by where it lands, since Home Manager keys the xdg ones by
  # their absolute path.
  homeFile = host: target:
    lib.findFirst (f: f.enable && f.target == target) null
      (builtins.attrValues host.config.home-manager.users.martin.home.file);
  has = host: target: homeFile host target != null;

  hostChecks = host: {
    # Beside the credentials files of the shares the boxes serve, and in
    # the form the program reads: a MAC address for every box it names.
    nas-devices-file-in-mounts =
      let devices = builtins.fromJSON (builtins.readFile (homeFile host "mounts/.nas_devices.json").source); in
      has host "mounts/.nas_devices.json"
      && devices.mac_addresses != { }
      && builtins.all builtins.isString (builtins.attrValues devices.mac_addresses)
      && builtins.all (name: devices.mac_addresses ? ${name})
        (builtins.attrNames (devices.ip_addresses or { })
          ++ builtins.attrNames (devices.mountpoints or { }));
    # Everything uv needs to run it, and nothing it would have to write to.
    nas-program-installed =
      let program = (homeFile host ".local/share/nasboxes").source; in
      has host ".local/share/nasboxes"
      && builtins.all (file: builtins.pathExists "${program}/${file}")
        [ "pyproject.toml" "uv.lock" "src/nasboxes/cli.py" ];
    nas-commands-are-fish-functions = builtins.all
      (command: has host ".config/fish/functions/${command}.fish")
      [ "naswake" "nasoff" "nasstatus" ];
    # The functions run the program with uv.
    nas-commands-have-uv = builtins.any (pkg: lib.getName pkg == "uv")
      host.config.environment.systemPackages;
  };
in
lib.concatMapAttrs
  (name: host: lib.mapAttrs' (check: value: lib.nameValuePair "${name}: ${check}" (holds value))
    (hostChecks host))
  flake.nixosConfigurations
