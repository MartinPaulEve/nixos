# The NAS boxes' API on animal (hosts/animal/nas-api.nix) and the proxy in
# front of it (hosts/animal/traefik.nix) on a running system. A NixOS test
# that boots the modules in a small VM with two networks, as
# tests/animal_ollama_vm.nix does: one stands in for the tailnet, whose
# interface the server trusts, and the other is the home network, which has
# a NAS box on it (a machine that answers pings, takes SSH logins and lets
# martin shut it down) and somebody who should get no answer.
#
# It tries what the program's own tests (tests/nas_test.sh) cannot, since
# they run against a made-up network:
#
#   - both stacks come up at boot, from images built here, with no network
#     to fetch anything from;
#   - the proxy serves the API to the tailnet and to nobody else, and picks
#     up another container from its labels alone;
#   - the commands, run on a machine on the tailnet, get things done here:
#     a wake-up packet really goes out on the home network, a share really
#     is mounted and unmounted on the server by the helper outside the
#     container, and the box really is logged in to and shut down, with the
#     key the API made for itself;
#   - a request that is not signed, or is signed with a key that is not on
#     the list, does none of that. The keys here are post-quantum ones, as
#     the real ones are.
#
# Unlike tests/hosts.nix this builds and boots something (it needs KVM), so
# it is run by hand, after a change to either module or to the program:
#
#   nix build --impure --no-link -L -f tests/animal_nas_api_vm.nix
#
# What it cannot try is a box being woken: a virtual machine that is off has
# no network card listening. That the packet for it goes out is checked.
let
  flake = builtins.getFlake (toString ./..);
  system = builtins.currentSystem;
  pkgs = flake.inputs.nixpkgs.legacyPackages.${system};
  lib = pkgs.lib;

  mac = "02:00:00:00:00:a1";
  scratch = "/home/martin/mounts/scratch";

  # Keys made for the test: one the API is told about and one it is not.
  keys = pkgs.runCommand "nas-api-test-keys" { nativeBuildInputs = [ pkgs.openssh ]; } ''
    mkdir $out
    ssh-keygen -q -t mldsa44-ed25519 -N "" -C known -f $out/known
    ssh-keygen -q -t mldsa44-ed25519 -N "" -C stranger -f $out/stranger
    echo "martin namespaces=\"nasboxes-api\" $(cat $out/known.pub)" > $out/signers
  '';

  program = ../home/martin/nas/src;

  # The command line, as the fish functions run it, and a way of asking for
  # the things only the status screen has keys for.
  nas = pkgs.writeShellScriptBin "nas" ''
    PYTHONPATH=${program} exec ${pkgs.python3}/bin/python3 -c \
      'from nasboxes.cli import run; run()' "$@"
  '';
  nasAct = pkgs.writeShellScriptBin "nas-act" ''
    PYTHONPATH=${program} exec ${pkgs.python3}/bin/python3 -c '
    import json, os, sys
    from nasboxes.client import Api
    print(json.dumps(Api(os.environ["NAS_API"], os.environ["NAS_API_KEY"]).act(*sys.argv[1:])))
    ' "$@"
  '';

  # Writes down the first thing broadcast to the wake-up port.
  catchWake = pkgs.writers.writePython3Bin "catch-wake" { } ''
    import socket
    listener = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    listener.bind(("0.0.0.0", 9))
    while True:
        data, _ = listener.recvfrom(1024)
        if data:
            break
    with open("/tmp/woken", "w") as file:
        file.write(data.hex())
  '';

  # Some other API, of the kind that might be added later: a container that
  # serves one file, with labels for the proxy and nothing else.
  hello = pkgs.dockerTools.streamLayeredImage {
    name = "local/hello";
    contents = [ (pkgs.writeTextDir "srv/greeting" "hello from another container\n") ];
    config.Entrypoint = [ "${pkgs.python3}/bin/python3" "-m" "http.server" "--directory" "/srv" "8000" ];
  };
  helloCompose = pkgs.writeText "compose.yml" ''
    name: hello
    services:
      hello:
        image: ${hello.imageName}:${hello.imageTag}
        labels:
          traefik.enable: "true"
          traefik.http.routers.hello.rule: PathPrefix(`/hello`)
          traefik.http.routers.hello.entrypoints: web
          traefik.http.routers.hello.middlewares: hello-strip
          traefik.http.middlewares.hello-strip.stripprefix.prefixes: /hello
          traefik.http.services.hello.loadbalancer.server.port: "8000"
  '';
in
pkgs.testers.runNixOSTest {
  name = "animal-nas-api";

  nodes.server = { nodes, pkgs, ... }: {
    imports = [ ../hosts/animal/nas-api.nix ../modules/nixos/cifs-shares ];

    virtualisation.docker.enable = true;
    users.users.martin = { isNormalUser = true; uid = 1000; extraGroups = [ "docker" ]; };

    # The firewall every host has (modules/nixos/networking.nix), with the
    # second network's interface in the place of Tailscale's.
    networking.nftables.enable = true;
    networking.firewall.enable = true;
    networking.firewall.trustedInterfaces = [ "eth2" ];
    virtualisation.vlans = [ 1 2 ];

    # One box, at its address on the home network, with one share: by the
    # name the private mounts file gives it.
    nasApi.devicesFile = pkgs.writeText "nas_devices.json" (builtins.toJSON {
      mac_addresses.attic = mac;
      ip_addresses.attic = nodes.box.networking.primaryIPAddress;
      mountpoints.attic = [ "scratch" ];
    });
    nasApi.signersFile = "${keys}/signers";

    # The private mounts file, and the fstab entry it stands for: something
    # martin may mount, as the shares are. (A test VM has only the
    # filesystems named under `virtualisation`.)
    cifsShares.envFile = "/etc/nas-test/mounts.env";
    environment.etc."nas-test/mounts.env".text = "SCRATCH_MOUNTPOINT=${scratch}\n";
    virtualisation.fileSystems.${scratch} = {
      device = "tmpfs";
      fsType = "tmpfs";
      options = [ "noauto" "user" ];
    };
    systemd.tmpfiles.rules = [
      "d /home/martin/mounts 0755 martin users -"
      "d ${scratch} 0755 martin users -"
    ];

    environment.systemPackages = [ pkgs.curl ];
    virtualisation.diskSize = 8192;
    virtualisation.memorySize = 3072;
    virtualisation.cores = 2;
  };

  # A NAS box: on the home network only, taking SSH logins as martin, who
  # may shut it down through sudo without a password and do nothing else.
  nodes.box = { ... }: {
    virtualisation.vlans = [ 1 ];
    services.openssh.enable = true;
    services.openssh.authorizedKeysInHomedir = true;
    users.users.martin = { isNormalUser = true; uid = 1026; };
    security.sudo.extraRules = [{
      users = [ "martin" ];
      commands = [{ command = "/run/current-system/sw/bin/shutdown"; options = [ "NOPASSWD" ]; }];
    }];
  };

  # Another machine of martin's, somewhere else: it reaches the server over
  # the tailnet and cannot see the home network at all.
  nodes.tailnet = { pkgs, ... }: {
    virtualisation.vlans = [ 2 ];
    environment.systemPackages = [ pkgs.curl pkgs.openssh nas nasAct ];
  };

  # Somebody on the home network.
  nodes.stranger = { pkgs, ... }: {
    virtualisation.vlans = [ 1 ];
    networking.firewall.allowedUDPPorts = [ 9 ];
    environment.systemPackages = [ pkgs.curl catchWake ];
  };

  testScript = { nodes, ... }:
    let
      address = interface:
        (builtins.head nodes.server.networking.interfaces.${interface}.ipv4.addresses).address;
      api = "http://${address "eth2"}/nas";
      expectedPacket = lib.concatStrings (lib.genList (_: "ff") 6)
        + lib.concatStrings (lib.genList (_: lib.replaceStrings [ ":" ] [ "" ] mac) 16);
    in
    ''
      import json
      import time

      def as_known(command):
          return "NAS_API=${api} NAS_API_KEY=/root/known " + command

      def as_stranger(command):
          return "NAS_API=${api} NAS_API_KEY=/root/stranger " + command

      def get(path):
          return json.loads(tailnet.succeed("curl --fail --silent --max-time 20 ${api}" + path))

      start_all()

      with subtest("both stacks come up at boot, with nothing to download"):
          server.wait_for_unit("traefik-stack.service")
          server.wait_for_unit("nas-api-stack.service")
          server.wait_until_succeeds("curl --fail --silent --max-time 5 http://localhost/nas/boxes", timeout=180)

      with subtest("the API has a key of its own, which is martin's and private"):
          assert server.succeed("stat -c %U:%a /var/lib/nasboxes/.ssh/id_ed25519").strip() == "martin:600"

      with subtest("a machine on the tailnet can look"):
          tailnet.wait_for_unit("network.target")
          assert [box["name"] for box in get("/boxes")["boxes"]] == ["attic"]

      with subtest("the API finds the box on the home network, by ping and by its ssh port"):
          box.wait_for_unit("sshd.service")
          box.wait_for_open_port(22)
          tailnet.wait_until_succeeds(
              "curl --fail --silent --max-time 20 ${api}/boxes/status | grep -q '\"ssh\":true'", timeout=60)
          assert get("/boxes/status?probe=ping")["statuses"] == {"attic": {"on": True}}

      def row():
          return get("/boxes")["boxes"][0]

      def wait_for_row(holds, what):
          # Only asked what it knows, never to look: it has to notice.
          for _ in range(60):
              if holds(row()):
                  return
              time.sleep(1)
          raise Exception(f"the API never noticed that {what}: {row()}")

      with subtest("the API keeps what the status screen shows of the box, without being asked to look"):
          wait_for_row(lambda seen: seen["on"] and seen["ssh"], "the box is on and its ssh port answers")
          assert row()["local_address"] is not None
          assert row()["shares"] == [{"name": "scratch", "known": True, "mounted": False}]
          first = get("/boxes")["as_of"]
          for _ in range(60):
              if get("/boxes")["as_of"] > first:
                  break
              time.sleep(1)
          else:
              raise Exception("the API has not looked at the boxes again in a minute")

      with subtest("a machine on any other network gets no answer"):
          stranger.wait_for_unit("network.target")
          # It is on the wire and the server does hear it...
          stranger.succeed("ping -c 1 -W 5 ${address "eth1"}")
          # ...but neither the proxy nor the API is there for it.
          stranger.fail("curl --fail --silent --max-time 10 http://${address "eth1"}/nas/boxes")
          stranger.fail("curl --fail --silent --max-time 10 http://${address "eth1"}:${toString nodes.server.nasApi.port}/boxes")

      with subtest("the API itself is reached through the proxy and no other way"):
          tailnet.fail("curl --fail --silent --max-time 10 http://${address "eth2"}:${toString nodes.server.nasApi.port}/boxes")

      # The keys, as a machine keeps its own: private.
      tailnet.succeed("install -m 600 ${keys}/known /root/known; install -m 600 ${keys}/stranger /root/stranger")

      with subtest("a request that is not signed does nothing"):
          status = tailnet.succeed(
              "curl --silent --max-time 20 -o /dev/null -w '%{http_code}' -X POST ${api}/boxes/attic/shutdown")
          assert status.strip() == "401", status
          status = tailnet.succeed(
              "curl --silent --max-time 20 -o /dev/null -w '%{http_code}' -X POST ${api}/boxes/shutdown")
          assert status.strip() == "401", status

      with subtest("nor does one signed with a key that is not on the list"):
          said = tailnet.fail(as_stranger("nas off attic 2>&1"))
          assert "refused" in said, said
          said = tailnet.fail(as_stranger("nas wake 2>&1"))
          assert "refused" in said, said
          box.succeed("true")

      with subtest("naswake, signed with a post-quantum key, sends the wake-up packet on the home network"):
          stranger.succeed("systemd-run --unit=catch-wake catch-wake")
          stranger.wait_until_succeeds("ss -uln | grep -q ':9 '")
          said = tailnet.succeed(as_known("nas wake attic"))
          assert "attic: wake-up packet sent" in said, said
          stranger.wait_until_succeeds("test -s /tmp/woken", timeout=30)
          assert stranger.succeed("cat /tmp/woken").strip() == "${expectedPacket}"

      with subtest("waking every box at once works too"):
          said = tailnet.succeed(as_known("nas wake"))
          assert "attic: wake-up packet sent" in said, said

      with subtest("a share is mounted on the server, by the helper outside the container"):
          server.fail("mountpoint -q ${scratch}")
          result = json.loads(tailnet.succeed(as_known("nas-act mount attic")))
          assert result == {"attic": {"ok": True, "done": ["scratch"], "failed": []}}, result
          server.succeed("mountpoint -q ${scratch}")
          assert get("/boxes/shares")["shares"] == {
              "attic": [{"name": "scratch", "known": True, "mounted": True}]}
          assert row()["shares"] == [{"name": "scratch", "known": True, "mounted": True}]

      with subtest("a share mounted behind the API's back shows within its next few looks"):
          server.succeed("su martin -c 'umount ${scratch}'")
          wait_for_row(lambda seen: not seen["shares"][0]["mounted"], "the share was unmounted by hand")
          server.succeed("su martin -c 'mount ${scratch}'")
          wait_for_row(lambda seen: seen["shares"][0]["mounted"], "the share was mounted by hand")

      with subtest("and unmounted"):
          result = json.loads(tailnet.succeed(as_known("nas-act unmount")))
          assert result == {"attic": {"ok": True, "done": ["scratch"], "failed": []}}, result
          server.fail("mountpoint -q ${scratch}")

      with subtest("the helper is martin's alone, and mounts nothing but a user's own mountpoints"):
          assert server.succeed("stat -c %U:%a /run/nas-mounts/socket").strip() == "martin:600"
          said = server.succeed(
              "echo '{\"do\": \"mount\", \"path\": \"/\"}' | su martin -c 'nc -U -N /run/nas-mounts/socket'")
          assert "may not" in said, said

      with subtest("a box that has not been given the API's key is not shut down, and stays as it was"):
          tailnet.succeed(as_known("nas-act mount attic"))
          said = tailnet.fail(as_known("nas off attic 2>&1"))
          assert "Permission denied" in said, said
          box.succeed("true")

      with subtest("once it has the key, nasoff unmounts its share from the server and shuts it down"):
          key = server.succeed("cat /var/lib/nasboxes/.ssh/id_ed25519.pub").strip()
          box.succeed(
              "install -d -m 700 -o martin -g users /home/martin/.ssh",
              f"echo '{key}' > /home/martin/.ssh/authorized_keys",
              "chown martin:users /home/martin/.ssh/authorized_keys",
          )
          tailnet.succeed(as_known("nas-act mount attic"))
          server.succeed("mountpoint -q ${scratch}")
          said = tailnet.succeed(as_known("nas off attic"))
          assert "unmounted scratch (on ${address "eth2"})" in said, said
          assert "attic: shutting down" in said, said
          server.fail("mountpoint -q ${scratch}")
          box.wait_for_shutdown()

      with subtest("and the API sees that it has gone"):
          tailnet.wait_until_succeeds(
              "curl --fail --silent --max-time 20 '${api}/boxes/status?probe=ping' | grep -q '\"on\":false'",
              timeout=60)
          said = tailnet.succeed(as_known("nas off"))
          assert "attic: already off" in said, said
          wait_for_row(lambda seen: not seen["on"] and not seen["ssh"], "the box has gone off")
          assert row()["shares"] == [{"name": "scratch", "known": True, "mounted": False}]

      with subtest("another container is served as soon as it starts, from its labels alone"):
          server.succeed("${hello} | docker load --quiet")
          server.succeed("docker compose --file ${helloCompose} up --detach")
          tailnet.wait_until_succeeds(
              "curl --fail --silent --max-time 10 http://${address "eth2"}/hello/greeting | grep -q 'hello from another container'",
              timeout=60)
          # The first one is still there beside it.
          assert [box["name"] for box in get("/boxes")["boxes"]] == ["attic"]
          # And like it, the new one is not there for the home network.
          stranger.fail("curl --fail --silent --max-time 10 http://${address "eth1"}/hello/greeting")
    '';
}
