# The 16TB hard drive, mounted at boot at /srv/storage.
#
# One NTFS volume ("New Volume"), which Windows on this machine uses as well.
# It holds the media library Jellyfin serves (Library/; see jellyfin.nix)
# alongside other bulk data.
#
# Why /srv and not ~/mounts with the other volumes: /home/martin is closed to
# every account but martin's, so a service running under its own account
# could never reach anything mounted beneath it. ~/mounts/storage is a link
# to it, for finding it where the others are.
#
# Declaring the mount here is also what stops the file manager mounting the
# volume by itself under /run/media/martin when it is first clicked on.
#
# Two things to know about sharing the volume with Windows:
#
# - If Windows did not shut down cleanly, or hibernated (which its "Fast
#   Startup" does on every ordinary shutdown, unless turned off in the power
#   settings), the volume is marked as in use and Linux refuses to mount it.
#   The boot carries on without it (`nofail`). The cure is to boot Windows
#   and shut it down properly, with Fast Startup off.
#
# - NTFS has no owners of the Linux kind, so the mount says whose the files
#   are: martin's (uid 1000, group users), as when the file manager mounted
#   it. Permissions set from Linux are kept, though, and a copy that
#   preserves them (rsync -a) brings the source's across: anything that
#   arrives closed to other accounts stays unreadable to Jellyfin until
#   opened up (chmod -R u=rwX,go=rX).
{ ... }:

let
  mountPoint = "/srv/storage";
in
{
  # By UUID, like the central home volume: device names are not promised to
  # be the same from one boot to the next. systemd creates the mountpoint.
  fileSystems.${mountPoint} = {
    device = "/dev/disk/by-uuid/E616944A16941E1D";
    # The kernel's own NTFS driver.
    fsType = "ntfs3";
    options = [ "nofail" "noatime" "uid=1000" "gid=100" ];
    # Nothing on Linux can check an NTFS volume; Windows does that.
    noCheck = true;
  };

  systemd.tmpfiles.rules = [
    "L /home/martin/mounts/storage - - - - ${mountPoint}"
  ];
}
