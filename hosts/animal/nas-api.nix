# The NAS boxes' API: everything naswake, nasoff and nasstatus do, done here
# for whichever machine asks.
#
#   http://animal/nas/boxes            (the routes are listed at the top of
#                                       home/martin/nas/src/nasboxes/server.py)
#
# The boxes are woken, found and logged in to on the home network, and this
# is the machine that is on it. So the commands, on every machine including
# this one, ask this API (home/martin/nas.nix), and it does the work. It is
# the program in home/martin/nas, in a container
# (home/martin/nas/compose.yml, started at boot by ./compose-stacks.nix),
# behind the proxy (./traefik.nix), which is how it is reached and what
# decides who can reach it: this machine and the tailnet.
#
# Who may do what:
#
# - Looking (which boxes there are, which are on) is open to whoever can
#   reach it.
# - Anything that makes something happen has to be signed with an SSH key
#   on the list below: the keys that may log in to this machine (./ssh.nix),
#   and this machine's own. There is no password or token to keep or to
#   change; who may act is changed by changing who may log in, and
#   rebuilding. home/martin/nas/src/nasboxes/auth.py has how.
#
# Three things it needs from outside its container:
#
# - The home network. The container is on the machine's own network, not
#   one of Docker's, and has nothing else of the machine's.
#
# - An SSH key to log in to a box with, to shut it down. martin's own keys
#   are in a password manager that hands them out to a desktop session with
#   somebody at it, which a service started at boot is not. So it has a key
#   of its own, made the first time it starts and kept in
#   /var/lib/nasboxes/.ssh, and EACH BOX HAS TO BE TOLD TO ACCEPT IT, once:
#
#     cat /var/lib/nasboxes/.ssh/id_ed25519.pub        (here)
#
#   added as a line to ~/.ssh/authorized_keys of the login on the box.
#   Until then a shutdown fails with "Permission denied". The login also has
#   to be allowed `sudo shutdown -h now` without a password, as before.
#
# - Mounting. A container cannot mount for the machine it is on, short of
#   being given the run of it. A helper outside does it instead
#   (home/martin/nas/src/nasboxes/hostmounts.py): systemd starts one, as
#   martin, for each connection to a socket only martin may open, and it
#   will touch only what /etc/fstab lets a user mount — the shares of
#   modules/nixos/cifs-shares. So the API can do no more here than martin
#   can at a prompt.
#
# tests/animal_nas_api_vm.nix tries all this on a running system; its header
# says how to run it.
{ config, lib, pkgs, ... }:

let
  cfg = config.nasApi;

  # martin, by number: what the container runs as, so that the files and the
  # socket it is handed are its own. These are what NixOS gives the first
  # ordinary user and the group `users`.
  uid = "1000";
  gid = "100";

  # The program's sources, and nothing else that lies about beside them.
  program = lib.fileset.toSource {
    root = ../../home/martin/nas/src;
    fileset = lib.fileset.fileFilter (file: file.hasExt "py") ../../home/martin/nas/src;
  };

  python = pkgs.python3.withPackages (ps: [ ps.fastapi ps.uvicorn ]);

  # The list of who may act, as ssh-keygen wants it: every key under the
  # one name, and good for signing requests to this API and nothing else.
  signersFile = pkgs.writeText "nas-api-signers"
    (lib.concatMapStrings (key: "martin namespaces=\"nasboxes-api\" ${key}\n") cfg.signers);

  # What the container finds in /etc: the boxes, who may act, and who it is
  # itself (ssh will not run for a user it cannot look up).
  etc = pkgs.runCommand "nas-api-etc" { } ''
    mkdir -p $out/etc/nasboxes
    cp ${cfg.devicesFile} $out/etc/nasboxes/devices.json
    cp ${cfg.signersFile} $out/etc/nasboxes/signers
    echo "martin:x:${uid}:${gid}:martin:/var/lib/nasboxes:/bin/sh" > $out/etc/passwd
    echo "users:x:${gid}:" > $out/etc/group
  '';
in
{
  imports = [ ./compose-stacks.nix ./traefik.nix ];

  options.nasApi = {
    port = lib.mkOption {
      type = lib.types.port;
      default = 8377;
      description = ''
        The port the API listens on, on this machine alone (127.0.0.1). The
        proxy is how it is reached from anywhere else.
      '';
    };
    signers = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      description = "The SSH public keys whose holders may wake, shut down and mount.";
    };
    signersFile = lib.mkOption {
      type = lib.types.path;
      default = signersFile;
      defaultText = lib.literalMD "a file made from `nasApi.signers`";
      description = "The same list as a file, in the form of ssh-keygen's ALLOWED SIGNERS.";
    };
    devicesFile = lib.mkOption {
      type = lib.types.path;
      default = ../../home/martin/nas/nas_devices.json;
      description = "The boxes: the devices file every machine has in ~/mounts.";
    };
  };

  config = {
    # Whoever may log in here, and this machine's own key, which is what
    # the commands sign with when they are run here.
    nasApi.signers = config.users.users.martin.openssh.authorizedKeys.keys
      ++ [ (lib.fileContents ./id_mldsa44_ed25519.pub) ];

    composeStacks.nas-api = {
      description = "The NAS boxes' API";
      composeFile = ../../home/martin/nas/compose.yml;
      image = pkgs.dockerTools.streamLayeredImage {
        name = "local/nas-api";
        contents = [ etc ];
        # Where the compose file mounts things.
        extraCommands = "mkdir -p run/nas-mounts var/lib/nasboxes; mkdir -m 1777 tmp";
        config = {
          Entrypoint = [ "${python}/bin/python" "-m" "nasboxes.server" ];
          User = "${uid}:${gid}";
          Env = [
            "PYTHONPATH=${program}"
            "PYTHONDONTWRITEBYTECODE=1"
            "PYTHONUNBUFFERED=1"
            # ssh and ssh-keygen; ip, for the machine's addresses and
            # neighbours; ping.
            "PATH=${lib.makeBinPath [ pkgs.openssh pkgs.iproute2 pkgs.iputils ]}"
            "HOME=/var/lib/nasboxes"
            "NAS_DEVICES_FILE=/etc/nasboxes/devices.json"
            "NAS_MOUNTS_FILE=/etc/nasboxes/mounts.env"
            "NAS_API_SIGNERS=/etc/nasboxes/signers"
            "NAS_MOUNT_SOCKET=/run/nas-mounts/socket"
          ];
        };
      };
      environment = {
        NAS_UID = uid;
        NAS_GID = gid;
        NAS_API_PORT = toString cfg.port;
      };
      requires = [ "nas-api-key.service" "nas-mounts.socket" ];
      # A copy of the private mounts file for the container to read, or an
      # empty one on a machine that has none: Docker, asked to hand over a
      # file that is not there, makes a directory of that name instead.
      preStart = ''
        install -m 0640 -g users /dev/null /run/nas-api-stack/mounts.env
        if [ -r ${lib.escapeShellArg config.cifsShares.envFile} ]; then
          cat ${lib.escapeShellArg config.cifsShares.envFile} > /run/nas-api-stack/mounts.env
        fi
      '';
    };

    # The key the API logs in to a box with: made once, and martin's.
    systemd.services.nas-api-key = {
      description = "The SSH key the NAS boxes' API logs in to a box with";
      path = [ pkgs.openssh ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        User = "martin";
        Group = "users";
        StateDirectory = "nasboxes";
        StateDirectoryMode = "0700";
      };
      script = ''
        mkdir -p -m 700 /var/lib/nasboxes/.ssh
        if [ ! -f /var/lib/nasboxes/.ssh/id_ed25519 ]; then
          ssh-keygen -q -t ed25519 -N "" -C "nas-api@${config.networking.hostName}" \
            -f /var/lib/nasboxes/.ssh/id_ed25519
        fi
      '';
    };

    # The helper that mounts for it: one for each connection, which is one
    # request.
    systemd.sockets.nas-mounts = {
      description = "Mounting martin's shares for the NAS boxes' API";
      wantedBy = [ "sockets.target" ];
      socketConfig = {
        ListenStream = "/run/nas-mounts/socket";
        Accept = true;
        SocketUser = "martin";
        SocketMode = "0600";
      };
    };
    systemd.services."nas-mounts@" = {
      description = "Mount or unmount one of martin's shares for the NAS boxes' API";
      # mount and umount as an ordinary user may run them (/run/wrappers).
      path = [ "/run/wrappers" pkgs.util-linux ];
      environment.PYTHONPATH = "${program}";
      serviceConfig = {
        User = "martin";
        Group = "users";
        ExecStart = "${pkgs.python3}/bin/python3 -m nasboxes.hostmounts";
        StandardInput = "socket";
        StandardOutput = "socket";
        StandardError = "journal";
      };
    };
  };
}
