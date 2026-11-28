# animal's onboard Bluetooth: does the system animal boots have what it takes
# to bring the adapter up?
#
# The adapter is the Bluetooth half of the MediaTek MT7927 on the
# motherboard, USB device 0489:e13a. It needs two things, and for a long time
# Linux had neither: a kernel whose Bluetooth driver knows that device (7.1
# onwards), and a firmware file the driver loads into it, which linux-firmware
# does not carry (modules/hardware/mt7927-bluetooth.nix). With either one
# missing the adapter is listed but will not switch on.
#
# This asks the kernel modules animal is built with which device they claim
# and which firmware files they will ask for, and looks for those files among
# the firmware animal is built with. Nothing here names the firmware file: if
# a later kernel asks for a different one, this fails until it is supplied.
#
# Unlike tests/hosts.nix this builds something (animal's kernel modules and
# firmware, both normally already in the store), so it is run by hand, after
# a kernel or firmware change:
#
#   nix build --impure --no-link -L -f tests/animal_bluetooth.nix
#
# What it cannot tell is whether the adapter then works: that needs the
# machine itself (`bluetoothctl show` should list a controller).
let
  flake = builtins.getFlake (toString ./..);
  inherit (flake.nixosConfigurations.animal) config pkgs;

  kernelVersion = config.boot.kernelPackages.kernel.modDirVersion;
in
pkgs.runCommand "animal-onboard-bluetooth" { nativeBuildInputs = with pkgs; [ kmod python3 xz ]; } ''
  modules=${config.system.modulesTree}
  firmware=${config.hardware.firmware}/lib/firmware

  # The adapter's entry in the Bluetooth driver's table of the devices it
  # knows how to start. That table is not among the aliases modinfo prints
  # (every Bluetooth adapter is claimed by a catch-all, which is how an older
  # kernel comes to list this one without being able to start it), so it is
  # read out of the module: a `struct usb_device_id` matching on vendor and
  # product, little-endian.
  btusb=$(modinfo -b "$modules" -k ${kernelVersion} -n btusb)
  entry='struct.pack("<HHH", 0x0003, 0x0489, 0xe13a)'
  if ! xz -dc "$btusb" |
    python3 -c "import struct, sys; sys.exit($entry not in sys.stdin.buffer.read())"; then
    echo "FAIL: kernel ${kernelVersion} has no driver for the adapter (USB 0489:e13a)"
    exit 1
  fi

  # The firmware the MediaTek Bluetooth driver says it loads into this chip.
  wanted=$(modinfo -b "$modules" -k ${kernelVersion} -F firmware btmtk | grep -i mt7927 || true)
  if [ -z "$wanted" ]; then
    echo "FAIL: the driver in kernel ${kernelVersion} names no firmware for the MT7927"
    exit 1
  fi

  # Each one present, as it is or compressed (the kernel reads both).
  for file in $wanted; do
    found=
    for candidate in "$firmware/$file" "$firmware/$file".*; do
      if [ -e "$candidate" ]; then
        echo "found $candidate"
        found=yes
      fi
    done
    if [ -z "$found" ]; then
      echo "FAIL: firmware $file is not installed"
      exit 1
    fi
  done

  touch $out
''
