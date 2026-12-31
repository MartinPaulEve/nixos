# The NAS boxes: which ones there are, and the program that wakes them,
# watches them and shuts them down.
#
#   naswake [name...]    wake boxes by Wake-on-LAN (all of them if none named)
#   nasoff [name...]     shut boxes down over ssh (likewise)
#   nasstatus            a screen showing what the API knows of each box;
#                        w wakes the selected box, s shuts it down, m mounts
#                        its shares on animal and u unmounts them
#
# Those three are fish functions (./functions, installed by fish.nix), and
# each runs the program in ./nas with uv, as martin: nothing here needs
# root.
#
# The boxes are woken, found and logged in to on the home network, which
# only animal is on. So the commands do none of that themselves. They ask
# the API on animal (hosts/animal/nas-api.nix, which is the same program),
# over the tailnet, and work the same on every machine: http://animal/nas.
# A request that makes something happen is signed with the machine's SSH
# key for logging in to animal, ~/.ssh/id_mldsa44_ed25519; there is no
# password to keep. The one thing a command does itself is unmount its own
# machine's shares of a box before asking for the box to be shut down.
#
# The boxes are listed in ./nas/nas_devices.json:
#
#   {
#     "mac_addresses": { "lg": "00:11:22:aa:bb:cc", ... },
#     "ip_addresses":  { "lg": "192.168.1.20", ... },
#     "mountpoints":   { "lg": ["lg1", "lg2"], ... }
#   }
#
# mac_addresses names each box and is what a wake-up packet is made from.
# ip_addresses is a box's address on the home network, where it is looked
# for and logged in to; a box left out of it is found by its MAC address
# instead. A Tailscale address is refused there: Tailscale is not how these
# are reached. mountpoints says which fstab mounts are shares on which box,
# as many as it has: each is a slot of the private mounts file
# (modules/nixos/cifs-shares), which says where it is mounted on the machine
# in question, or else a full path.
#
# It is the API that reads that file, and the commands have the list from
# the API, so a change to it arrives everywhere when animal is rebuilt. A
# copy is also put beside the credentials files of the shares the boxes
# serve, for reference; like every file Home Manager places it cannot be
# edited there.
{ lib, ... }:

{
  home.file."mounts/.nas_devices.json".source = ./nas/nas_devices.json;

  # Only what uv needs to run the program. It is read-only here, like
  # everything in the Nix store, so the functions have uv keep the
  # virtualenv in ~/.cache/nasboxes; the first run on a machine fetches
  # what the program is built on, and needs the network for it.
  xdg.dataFile."nasboxes".source = lib.fileset.toSource {
    root = ./nas;
    fileset = lib.fileset.unions [
      ./nas/pyproject.toml
      ./nas/uv.lock
      # Not the bytecode Python leaves beside its sources when the tests
      # have been run in this checkout.
      (lib.fileset.fileFilter (file: file.hasExt "py") ./nas/src)
    ];
  };
}
