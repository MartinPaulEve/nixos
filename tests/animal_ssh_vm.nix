# Logging in to animal over SSH (hosts/animal/ssh.nix) on a running system:
# which keys get in. A NixOS test that boots the module in a small VM beside
# a second machine standing in for the laptop, and logs in from one to the
# other with keys made for the occasion — the laptop's own private key never
# leaves the laptop, so the test adds stand-ins of each kind to the list.
#
# Unlike tests/hosts.nix this builds and boots something (it needs KVM), so
# it is run by hand, after a change to the module or to sshd's settings:
#
#   nix build --impure --no-link -L -f tests/animal_ssh_vm.nix
#
# What it cannot try is the laptop's real key, or the laptop's own record of
# which machine animal is: those are tried by logging in.
let
  flake = builtins.getFlake (toString ./..);
  system = builtins.currentSystem;
  pkgs = flake.inputs.nixpkgs.legacyPackages.${system};
  lib = pkgs.lib;

  # Key pairs for the test alone, made when it is first built:
  #   laptop   a post-quantum key, on the list
  #   byhand   a post-quantum key that is only ever put in
  #            ~/.ssh/authorized_keys on the server, by hand
  keys = pkgs.runCommand "animal-ssh-test-keys" { nativeBuildInputs = [ pkgs.openssh ]; } ''
    mkdir $out
    ssh-keygen -q -t mldsa44-ed25519 -N "" -C laptop -f $out/laptop
    ssh-keygen -q -t mldsa44-ed25519 -N "" -C byhand -f $out/byhand
  '';
  publicKey = name: lib.fileContents "${keys}/${name}.pub";
in
pkgs.testers.runNixOSTest {
  name = "animal-ssh";

  nodes.server = { ... }: {
    imports = [ ../hosts/animal/ssh.nix ];

    # sshd as every host runs it (modules/nixos/security.nix).
    services.openssh = {
      enable = true;
      settings = {
        PasswordAuthentication = false;
        KbdInteractiveAuthentication = false;
        PermitRootLogin = "no";
      };
    };

    users.users.martin = {
      isNormalUser = true;
      # Beside the laptop's real key, which the module lists.
      openssh.authorizedKeys.keys = [ (publicKey "laptop") ];
    };
  };

  nodes.client = { ... }: { };

  testScript = ''
    # No agent, no passwords, no questions: the named key or nothing.
    ssh = (
        "ssh -o BatchMode=yes -o ConnectTimeout=10 -o IdentitiesOnly=yes"
        " -o IdentityAgent=none -o UpdateHostKeys=yes"
    )

    def login(key, options="-o StrictHostKeyChecking=accept-new"):
        return f"{ssh} {options} -i /root/{key} martin@server sleep 1"

    start_all()
    server.wait_for_unit("sshd.service")
    server.wait_for_open_port(22)
    client.wait_for_unit("network.target")
    client.succeed("install -m 600 ${keys}/laptop ${keys}/byhand /root/")

    with subtest("a post-quantum key on the list logs in"):
        client.succeed(login("laptop"))

    with subtest("a key put in ~/.ssh/authorized_keys by hand does not"):
        server.succeed(
            "install -d -m 700 -o martin -g users /home/martin/.ssh",
            "install -m 600 -o martin -g users ${keys}/byhand.pub"
            " /home/martin/.ssh/authorized_keys",
        )
        client.fail(login("byhand"))

    with subtest("the server has a post-quantum host key"):
        client.succeed(
            "ssh-keyscan -t mldsa44-ed25519 server 2>/dev/null"
            " | grep -q ' ssh-mldsa44-ed25519 '"
        )

    with subtest("a machine that knew only the old host key learns the new one by logging in"):
        client.succeed("ssh-keyscan -t ed25519 server > /root/.ssh/known_hosts 2>/dev/null")
        client.succeed("grep -q ' ssh-ed25519 ' /root/.ssh/known_hosts")
        client.succeed(login("laptop", "-o StrictHostKeyChecking=yes"))
        client.succeed("grep -q ' ssh-mldsa44-ed25519 ' /root/.ssh/known_hosts")
  '';
}
