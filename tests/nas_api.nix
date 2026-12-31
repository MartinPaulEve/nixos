# Checks for the NAS boxes' API (hosts/animal/nas-api.nix) and the proxy in
# front of it (hosts/animal/traefik.nix): that animal runs both from boot,
# that only the tailnet can reach them, that the keys which may act are the
# keys which may log in, and that no other machine has any of it.
#
# Part of tests/hosts.nix, so scripts/check_hosts.sh runs them. What the API
# does is tested in tests/nas_test.sh, and the whole of it on a running
# system in tests/animal_nas_api_vm.nix.
{ flake, lib }:

let
  # A check that cannot be evaluated has failed, not stopped the run.
  holds = e: let r = builtins.tryEval e; in r.success && r.value;

  stacks = [ "traefik-stack" "nas-api-stack" ];

  # Every port the firewall opens, on any interface: none of them may be
  # the proxy's or the API's own.
  opened = cfg:
    cfg.networking.firewall.allowedTCPPorts
    ++ lib.concatMap (interface: interface.allowedTCPPorts)
      (builtins.attrValues cfg.networking.firewall.interfaces);

  # Without the modules there is nothing to look at, and a missing
  # attribute stops the whole run instead of failing one check.
  present = cfg:
    cfg ? nasApi
    && builtins.all (unit: cfg.systemd.services ? ${unit}) (stacks ++ [ "nas-mounts@" ])
    && cfg.systemd.sockets ? nas-mounts;

  animalChecks = cfg: builtins.mapAttrs (_: check: present cfg && check) {
    # Both stacks are units that start with the machine, once Docker has.
    nas-api-starts-at-boot = builtins.all
      (unit:
        builtins.elem "multi-user.target" cfg.systemd.services.${unit}.wantedBy
        && builtins.elem "docker.service" cfg.systemd.services.${unit}.after)
      stacks;
    # Nothing is fetched at boot: each stack's image is built with the system.
    nas-api-images-are-built-here = builtins.all
      (stack: lib.isDerivation cfg.composeStacks.${stack}.image)
      [ "traefik" "nas-api" ];
    # The proxy listens on port 80 and the API behind it on one of its own;
    # neither is opened, so only the tailnet, which is let in for
    # everything, gets an answer (as for Ollama).
    nas-api-not-open-to-every-network =
      !(builtins.elem 80 (opened cfg))
      && !(builtins.elem cfg.nasApi.port (opened cfg))
      && builtins.elem cfg.services.tailscale.interfaceName
        cfg.networking.firewall.trustedInterfaces;
    # Whoever may log in to animal may act on the boxes, and so may animal
    # itself. Nobody else.
    nas-api-signers-are-those-who-may-log-in =
      lib.sort builtins.lessThan cfg.nasApi.signers
      == lib.sort builtins.lessThan
        (cfg.users.users.martin.openssh.authorizedKeys.keys
          ++ [ (lib.fileContents ../hosts/animal/id_mldsa44_ed25519.pub) ]);
    nas-api-signers-are-post-quantum-keys =
      cfg.nasApi.signers != [ ]
      && builtins.all (lib.hasPrefix "ssh-mldsa44-ed25519 ") cfg.nasApi.signers;
    # The boxes it knows are the ones every machine's devices file lists.
    nas-api-reads-the-devices-file =
      builtins.readFile cfg.nasApi.devicesFile
      == builtins.readFile ../home/martin/nas/nas_devices.json;
    # The helper that mounts for it answers on a socket only martin may
    # open, and runs as martin: it can do no more than martin can.
    nas-api-mount-helper-is-martins =
      cfg.systemd.sockets.nas-mounts.socketConfig.SocketUser == "martin"
      && cfg.systemd.sockets.nas-mounts.socketConfig.SocketMode == "0600"
      && cfg.systemd.services."nas-mounts@".serviceConfig.User == "martin";
    # Docker is what runs them.
    nas-api-has-docker = cfg.virtualisation.docker.enable;
  };

  # The API is on animal alone; every other machine only asks it.
  otherChecks = cfg: {
    nas-api-is-animals-alone =
      !(builtins.any (unit: cfg.systemd.services ? ${unit}) stacks)
      && !(cfg.systemd.sockets ? nas-mounts);
  };
in
lib.concatMapAttrs
  (name: host: lib.mapAttrs' (check: value: lib.nameValuePair "${name}: ${check}" (holds value))
    ((if name == "animal" then animalChecks else otherChecks) host.config))
  flake.nixosConfigurations
