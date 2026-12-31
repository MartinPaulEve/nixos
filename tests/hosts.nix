# Cross-host checks: the Parallels guest (`nixos`) and every bare-metal
# machine under hosts/ must come out as the same system and the same home
# directory, differing only where the hardware genuinely differs.
#
# Pure evaluation — nothing is built, so x86_64 hosts can be checked from the
# aarch64 guest and vice versa. Run with scripts/check_hosts.sh, which prints
# every check and exits non-zero if any is false.
#
# Each check compares what the configurations *evaluate to* (package names,
# managed files, units, settings), never how the modules are written, so the
# modules can be reorganised freely as long as the result holds.
#
# A host added under hosts/ is picked up here automatically and held to the
# same checks; nothing in this file names it.
let
  flake = builtins.getFlake (toString ./..);
  lib = flake.inputs.nixpkgs.lib;

  # The reference machine, and everything compared against it. nixos-vm-x86
  # is the guest's own config rebuilt for QEMU, not a machine of its own.
  vm = flake.nixosConfigurations.nixos.config;
  metalHosts = removeAttrs flake.nixosConfigurations [ "nixos" "nixos-vm-x86" ];

  hm = cfg: cfg.home-manager.users.martin;

  names = pkgs: lib.unique (lib.sort builtins.lessThan (map lib.getName pkgs));

  # only: what is in `a` but not in `b`.
  only = a: b: lib.subtractLists b a;

  # GPU driver pieces are the one open-ended hardware difference: which
  # packages and units a driver brings is the driver's business.
  # (acpid is one of them: the NVIDIA module enables it for power events.)
  isGpuDriver = n: lib.hasPrefix "nvidia" n || n == "acpid";
  withoutGpuDriver = builtins.filter (n: !(isGpuDriver n));

  # Things that legitimately exist on one side only. Anything else that
  # differs is a parity bug. Lists are sorted, as `only` returns them.
  vmOnlySystemPackages = [
    "prl-tools" # Parallels guest tools
  ];
  metalOnlySystemPackages = [
    # Firmware updates for real hardware (modules/hardware/amd.nix).
    "fwupd"
    # GNOME's file indexer: switched off on the guest (power.nix) because the
    # XDG folders there are fuse-mounted Mac shares; on local disks it is the
    # stock GNOME behaviour.
    "localsearch"
    # Voice dictation; upstream builds it for x86_64 only
    # (modules/nixos/wispr-flow, checked in tests/wispr_flow.nix).
    "wispr-flow"
  ];
  # Its login entry, menu entry and GNOME Shell extension
  # (home/martin/wispr-flow.nix).
  wisprFlowHomeFiles = [
    "/home/martin/.config/autostart/ai.wispr.Flow.desktop"
    "/home/martin/.local/share/applications/ai.wispr.Flow.desktop"
    "/home/martin/.local/share/gnome-shell/extensions/wispr-flow@wispr.ai"
  ];
  vmOnlyHomeFiles = [
    "/home/martin/.config/monitors.xml" # pins the virtual display
    "/home/martin/.config/systemd/user/default.target.wants/mac-folder-links.service"
    "/home/martin/.config/systemd/user/graphical-session.target.wants/transcribe-client.service"
    "/home/martin/.config/systemd/user/mac-folder-links.service"
    "/home/martin/.config/systemd/user/transcribe-client.service"
  ];
  vmOnlyUserServices = [
    "mac-folder-links"
    "transcribe-client" # hotkey + paste only; the Mac host transcribes
  ];

  # Voice transcription follows the hardware (home/martin/transcribe.nix): the
  # guest is a client of the Mac, and a machine with an NVIDIA card does its
  # own transcription under a unit of its own. Both keep their settings in
  # the same transcribe.toml; a machine with neither has none.
  hasNvidia = cfg: builtins.elem "nvidia" cfg.services.xserver.videoDrivers;
  transcribeToml = "/home/martin/.local/share/mpe-transcribe/transcribe.toml";
  standaloneTranscribeFiles = [
    "/home/martin/.config/systemd/user/graphical-session.target.wants/transcribe.service"
    "/home/martin/.config/systemd/user/transcribe.service"
  ];

  # sshfs mounts a host has opted out of (sshfsMounts.exclude, set in its own
  # file) are missing there by design: their units, and the files behind them.
  excludedMountServices = cfg: map (n: "sshfs-${n}") cfg.sshfsMounts.exclude;
  excludedMountFiles = cfg: builtins.filter
    (f: builtins.any (u: lib.hasSuffix "/${u}.service" f) (excludedMountServices cfg))
    (homeFiles vm);

  # Fixes for one machine's own hardware, which no other machine should have.
  quirkServices = {
    animal = [ "usb-hub-recover" ]; # modules/hardware/usb-hub-recover.nix
  };

  # What one machine is there to do besides being a desktop: a service no
  # other machine runs.
  hostServices = {
    animal = [
      "jellyfin" # hosts/animal/jellyfin.nix
      # hosts/animal/ollama.nix: the server, the unit that downloads the
      # model, and the one that loads it onto the graphics card.
      "ollama"
      "ollama-model-loader"
      "ollama-preload"
      # hosts/animal/traefik.nix, the proxy in front of this machine's APIs,
      # and hosts/animal/nas-api.nix, the NAS boxes' API behind it: each a
      # Docker Compose stack.
      "nas-api-stack"
      "traefik-stack"
    ];
  };
  # ...and the programs that come with such a service.
  hostSystemPackages = {
    animal = [ "ollama" ]; # hosts/animal/ollama.nix
  };

  # User services one machine has for its own disks, each with the target
  # that starts it, and the files behind them.
  hostUserServices = {
    animal = {
      central-home-links = "default.target"; # hosts/animal/central-home.nix
      dropbox = "graphical-session.target"; # hosts/animal/dropbox.nix
    };
  };
  hostHomeFiles = name: lib.concatLists (lib.mapAttrsToList
    (unit: target: [
      "/home/martin/.config/systemd/user/${target}.wants/${unit}.service"
      "/home/martin/.config/systemd/user/${unit}.service"
    ])
    (hostUserServices.${name} or { }))
  ++ (hostOwnHomeFiles.${name} or [ ]);
  # Other files in one machine's home directory only.
  hostOwnHomeFiles = {
    # Keeps the Dropbox client's own login entry switched off
    # (hosts/animal/dropbox.nix).
    animal = [ "/home/martin/.config/autostart/dropbox.desktop" ];
  };

  # The Unison profile (home/martin/unison.nix), as the text that lands in
  # ~/.unison/default.prf, split into the folders it synchronises (in the
  # order Unison takes them) and everything else: roots, options, ignores.
  unisonLines = cfg:
    let f = (hm cfg).home.file.".unison/default.prf"; in
    lib.splitString "\n" (if f.text != null then f.text else builtins.readFile f.source);
  isUnisonPath = lib.hasPrefix "path = ";
  unisonPaths = cfg:
    map (lib.removePrefix "path = ") (builtins.filter isUnisonPath (unisonLines cfg));
  unisonWithoutPaths = cfg: builtins.filter (l: !(isUnisonPath l)) (unisonLines cfg);

  # Machines that synchronise folders of their own choosing. Any other
  # machine synchronises the same ones as the guest.
  hostUnisonPaths = {
    animal = [
      "Documents/Work/Uni"
      "Documents/Work/Consulting"
      "Documents/Personal"
      "Documents/Work/Programming"
      "Documents/Work/Michigan"
    ];
  };

  sorted = lib.sort builtins.lessThan;
  vmOnlyServices = [ "powertop" "prltoolsd" ];
  metalOnlyServices = [
    # The Parallels module turns timesyncd off (the Mac host keeps the guest's
    # clock); real hardware needs its own NTP client.
    "systemd-timesyncd"
  ];

  homeFiles = cfg: lib.sort builtins.lessThan
    (lib.mapAttrsToList (_: f: "${(hm cfg).home.homeDirectory}/${f.target}")
      (lib.filterAttrs (_: f: f.enable) (hm cfg).home.file));

  userServices = cfg: builtins.attrNames (hm cfg).systemd.user.services;

  # Minus the filesystem tools, which follow each machine's own disks
  # (btrfs-progs for a btrfs root, e2fsprogs for ext4): NixOS derives them
  # from the hardware scan and lists them in system.fsPackages.
  systemPkgs = cfg:
    only (names cfg.environment.systemPackages) (names cfg.system.fsPackages);
  userPkgs = cfg: names cfg.users.users.martin.packages;
  # ghostty is the same program on both; the guest wraps it for software GL
  # (home/martin/ghostty.nix), which only changes the derivation name.
  homePkgs = cfg: names (map
    (p: if lib.getName p == "ghostty-softgl" then { pname = "ghostty"; } else p)
    (hm cfg).home.packages);
  fonts = cfg: names cfg.fonts.packages;

  # The ghostty software-GL override is the one intended settings difference.
  ghosttySettings = cfg: removeAttrs (hm cfg).programs.ghostty.settings [ "env" ];

  groups = cfg: lib.sort builtins.lessThan cfg.users.users.martin.extraGroups;

  # GNOME's keyboard input sources, as dconf prints them, and the dconf
  # settings without them.
  inputSourcesKey = "org/gnome/desktop/input-sources";
  inputSources = cfg: toString (hm cfg).dconf.settings.${inputSourcesKey}.sources;
  onlyInputSource = name: "@a(ss) [@(ss) ('xkb','${name}')]";
  withoutInputSources = settings: settings // {
    ${inputSourcesKey} = removeAttrs settings.${inputSourcesKey} [ "sources" ];
  };

  enabledServices = cfg: lib.sort builtins.lessThan (builtins.attrNames
    (lib.filterAttrs (_: s: s.enable && s.wantedBy != [ ]) cfg.systemd.services));

  # --- Every machine, the guest included ----------------------------------
  # The immurok fingerprint key (modules/nixos/immurok): a daemon that talks
  # to the key over Bluetooth, an agent in the login session for its dialogs,
  # and a PAM module that asks the daemon for a fingerprint.
  everyHost = { nixos = vm; } // lib.mapAttrs (_: host: host.config) metalHosts;
  immurokChecks = cfg:
    let
      daemon = cfg.systemd.services.immurok-daemon or null;
      agent = cfg.systemd.user.services.immurok-session-agent or null;
      account = cfg.users.users.immurok or null;
      authRules = service: cfg.security.pam.services.${service}.rules.auth;
    in
    {
      immurok-installed = builtins.elem "immurok" (systemPkgs cfg);
      immurok-daemon-starts-at-boot = daemon != null && daemon.enable
        && builtins.elem "multi-user.target" daemon.wantedBy;
      # The daemon holds the pairing key, so it has an account of its own
      # that nobody logs in to.
      immurok-daemon-has-its-own-account = account != null
        && account.isSystemUser && account.group == "immurok"
        && cfg.users.groups ? immurok;
      # That account may talk to BlueZ, and there is a Bluetooth stack to
      # talk to.
      immurok-may-use-bluetooth = cfg.hardware.bluetooth.enable
        && builtins.elem "immurok" (names cfg.services.dbus.packages);
      immurok-agent-in-login-sessions = agent != null
        && builtins.elem "default.target" agent.wantedBy;
      # A fingerprint is an optional first factor for sudo and polkit: asked
      # for before the YubiKey and the password, and never required, so a
      # machine without the key to hand behaves as it did before.
      immurok-fingerprint-optional-and-first = builtins.all
        (service:
          let
            rules = authRules service;
            fingerprint = rules.immurok or null;
          in
          fingerprint != null && fingerprint.enable
          && fingerprint.control == "sufficient"
          && lib.hasSuffix "/lib/security/pam_immurok.so" fingerprint.modulePath
          && fingerprint.order < rules.u2f.order
          && rules.u2f.order < rules.unix.order)
        [ "sudo" "polkit-1" ];
      # Nowhere else: the login and lock screens are unlocked by the daemon
      # itself, not through PAM.
      immurok-only-for-sudo-and-polkit = builtins.attrNames
        (lib.filterAttrs (_: service: service.rules.auth ? immurok)
          cfg.security.pam.services)
        == [ "polkit-1" "sudo" ];
    };

  # GpgFrontend, the graphical front-end to GnuPG (modules/nixos/packages.nix):
  # on every machine, whichever processor it has.
  gpgfrontendChecks = cfg:
    let pinentry = cfg.programs.gnupg.agent.pinentryPackage; in
    {
      gpgfrontend-installed = builtins.elem "gpgfrontend" (systemPkgs cfg);
      # It looks along PATH for a graphical pinentry and warns at every start
      # when there is none, so the one gpg-agent asks through is there to be
      # found.
      gpgfrontend-finds-the-agents-pinentry = pinentry != null
        && builtins.elem (lib.getName pinentry) (systemPkgs cfg);
    };

  # PHP (modules/nixos/packages.nix) is the 8.6 series, from 8.6.1 on, on
  # every machine, and Composer runs on that same interpreter rather than on
  # whichever PHP its own package set would bring along.
  phpChecks = cfg:
    let
      named = n: lib.findFirst (p: lib.getName p == n) null cfg.environment.systemPackages;
      php = named "php-with-extensions";
      composer = named "composer";
    in
    {
      php-is-8-6 = php != null
        && lib.versions.majorMinor php.version == "8.6"
        && lib.versionAtLeast php.version "8.6.1";
      composer-runs-on-the-same-php = php != null && composer != null
        && builtins.any
          (input: lib.getName input == "php-with-extensions" && input.version == php.version)
          (composer.buildInputs ++ composer.nativeBuildInputs);
    };

  # ~/Documents is not a real folder everywhere: on the guest it is a link to
  # the Mac's, on animal a link onto the central home volume. Unison refuses
  # to look inside a link ("Documents is not a directory in one of the
  # replicas") unless told this one is to be followed, which costs nothing
  # where Documents is an ordinary folder.
  # The espanso configuration Home Manager places (home/martin/espanso.nix):
  # the options file and every match file, each linked on its own so that
  # match/packages, which espanso writes to, stays a plain folder.
  espansoFiles = [
    ".config/espanso/config/default.yml"
    ".config/espanso/match/base.yml"
    ".config/espanso/match/mine.yml"
  ];
  # Looked up by where a file lands (its target), since Home Manager keys
  # xdg.configFile entries by their absolute path.
  homeFile = cfg: name:
    lib.findFirst (f: f.enable && f.target == name) null
      (builtins.attrValues (hm cfg).home.file);
  homeFileText = cfg: name:
    let f = homeFile cfg name; in
    if f == null then null
    else if f.text != null then f.text
    else builtins.readFile f.source;
  espansoMatchFiles = cfg: builtins.filter
    (lib.hasPrefix ".config/espanso/match/")
    (map (f: f.target) (builtins.attrValues (hm cfg).home.file));
  espansoChecks = cfg: {
    espanso-config-from-home-manager =
      builtins.all (n: homeFileText cfg n != null) espansoFiles;
    espanso-match-files-declare-matches =
      espansoMatchFiles cfg != [ ]
      && builtins.all (n: lib.hasInfix "\nmatches:" ("\n" + homeFileText cfg n))
        (espansoMatchFiles cfg);
    espanso-package-folder-stays-writable =
      !(builtins.any (n: homeFile cfg n != null)
        [ ".config/espanso" ".config/espanso/config" ".config/espanso/match" ]);
    # Home Manager now provides the configuration before the first login,
    # so the unit no longer seeds one of its own.
    espanso-starts-without-seeding =
      !(cfg.systemd.user.services.espanso.serviceConfig ? ExecStartPre);
  };
  unisonChecks = cfg: {
    unison-follows-a-linked-documents =
      builtins.elem "follow = Path Documents" (unisonLines cfg);
  };

  # The newest kernel nixpkgs has, on the guest and the metal alike, rather
  # than its long-term default: hardware as recent as animal's has parts no
  # older kernel drives (modules/hardware/mt7927-bluetooth.nix).
  kernelChecks = name: {
    newest-kernel =
      let host = flake.nixosConfigurations.${name}; in
      host.config.boot.kernelPackages.kernel.version
      == host.pkgs.linuxPackages_latest.kernel.version;
  };

  # --- The Parallels guest keeps its hardware-specific pieces -------------
  vmChecks = {
    vm-is-aarch64 = vm.nixpkgs.hostPlatform.system == "aarch64-linux";
    vm-has-parallels = vm.hardware.parallels.enable;
    vm-hostname-unchanged = vm.networking.hostName == "nixos";
    vm-virtio-gpu-initrd = builtins.elem "virtio_gpu" vm.boot.initrd.kernelModules;
    vm-monitors-pinned =
      builtins.elem "/home/martin/.config/monitors.xml" (homeFiles vm);
    vm-no-amd-microcode = !vm.hardware.cpu.amd.updateMicrocode;
    vm-no-nvidia = !(builtins.elem "nvidia" vm.services.xserver.videoDrivers);
    # The guest's own Unison folders are not disturbed by another machine's.
    vm-unison-paths = unisonPaths vm == [
      "Documents/Work/Uni"
      "Documents/Work/Programming"
      "Documents/Work/Consulting"
      "Documents/Personal"
      "Documents/Programming"
    ];
    # The x86 test VM is the guest's config, so it keeps the guest's name.
    test-vm-hostname =
      flake.nixosConfigurations.nixos-vm-x86.config.networking.hostName == "nixos";
    at-least-one-metal-host = metalHosts != { };
    # Every directory under hosts/ is a machine, with nothing to register.
    every-host-directory-is-an-output =
      builtins.all (n: flake.nixosConfigurations ? ${n})
        (builtins.attrNames (lib.filterAttrs (_: t: t == "directory")
          (builtins.readDir ../hosts)));
  };

  # --- Every bare-metal host -----------------------------------------------
  metalChecks = name: host:
    let
      metal = host.config;
    in
    {
      # It is what it claims to be.
      is-x86_64 = metal.nixpkgs.hostPlatform.system == "x86_64-linux";
      no-parallels = !metal.hardware.parallels.enable;
      # The hostname is the host's directory name, so a new machine only
      # needs a new directory.
      hostname-is-directory-name =
        metal.networking.hostName == name && builtins.pathExists (../hosts + "/${name}");
      firmware = metal.hardware.enableRedistributableFirmware;
      no-virtio-gpu-initrd =
        !(builtins.elem "virtio_gpu" metal.boot.initrd.kernelModules);
      root-not-the-vm-disk =
        metal.fileSystems."/".device != vm.fileSystems."/".device;
      boot-is-efi-vfat = metal.fileSystems."/boot".fsType == "vfat";
      # Exactly one bootloader, installed as an EFI program: systemd-boot, or
      # GRUB for a host that imports modules/hardware/grub.nix. Both or
      # neither would leave a rebuild with no boot menu to write to.
      one-uefi-bootloader =
        metal.boot.loader.systemd-boot.enable != metal.boot.loader.grub.enable
        && (!metal.boot.loader.grub.enable
          || (metal.boot.loader.grub.efiSupport
            && metal.boot.loader.grub.device == "nodev"));
      # Each boot entry keeps a kernel and an initrd on the EFI partition.
      boot-menu-kept-short =
        (if metal.boot.loader.grub.enable
        then metal.boot.loader.grub.configurationLimit
        else metal.boot.loader.systemd-boot.configurationLimit) <= 10;
      same-kernel-series =
        metal.boot.kernelPackages.kernel.version == vm.boot.kernelPackages.kernel.version;
      # A host that asks for the NVIDIA driver gets all of it: the driver
      # under the display server, kernel modesetting (Wayland needs it), and
      # the module in the initrd so the boot splash draws on it.
      nvidia-complete =
        !(builtins.elem "nvidia" metal.services.xserver.videoDrivers)
        || (metal.hardware.nvidia.modesetting.enable
          && metal.hardware.graphics.enable
          && builtins.elem "nvidia_drm" metal.boot.initrd.kernelModules
          && lib.hasPrefix "nvidia" (lib.getName metal.hardware.nvidia.package));

      # Same packages.
      system-packages-vm-only =
        only (systemPkgs vm) (systemPkgs metal) == vmOnlySystemPackages;
      system-packages-metal-only =
        withoutGpuDriver (only (systemPkgs metal) (systemPkgs vm))
        == sorted (metalOnlySystemPackages ++ (hostSystemPackages.${name} or [ ]));
      user-packages-identical = userPkgs vm == userPkgs metal;
      home-packages-identical = homePkgs vm == homePkgs metal;
      fonts-identical = fonts vm == fonts metal;

      # Same home directory.
      home-files-vm-only = only (homeFiles vm) (homeFiles metal)
        == sorted (vmOnlyHomeFiles ++ excludedMountFiles metal
          ++ lib.optional (!hasNvidia metal) transcribeToml);
      home-files-metal-only = only (homeFiles metal) (homeFiles vm)
        == sorted (lib.optionals (hasNvidia metal) standaloneTranscribeFiles
          ++ wisprFlowHomeFiles
          ++ hostHomeFiles name);
      user-services-vm-only = only (userServices vm) (userServices metal)
        == sorted (vmOnlyUserServices ++ excludedMountServices metal);
      user-services-metal-only = only (userServices metal) (userServices vm)
        == sorted (lib.optional (hasNvidia metal) "transcribe"
          ++ builtins.attrNames (hostUserServices.${name} or { }));
      # A machine with the card to do it transcribes for itself, and only
      # for itself: no client of anything, and no network listener.
      transcribe-standalone-on-nvidia = !(hasNvidia metal)
        || builtins.all (lib.hasSuffix " transcribe --standalone") (lib.toList
          (hm metal).systemd.user.services.transcribe.Service.ExecStart);
      # An excluded mount is gone from the system side too: no mountpoint is
      # created for it.
      excluded-mounts-have-no-mountpoint = builtins.all
        (n: !(builtins.elem "d /home/martin/mounts/${n} 0755 martin users -"
          metal.systemd.tmpfiles.rules))
        metal.sshfsMounts.exclude;
      # Compared as JSON: GVariant values carry functions, which `==` rejects.
      # Minus the keyboard layout, which follows the hardware (below).
      dconf-identical = builtins.toJSON (withoutInputSources (hm vm).dconf.settings)
        == builtins.toJSON (withoutInputSources (hm metal).dconf.settings);
      ghostty-settings-identical = ghosttySettings vm == ghosttySettings metal;
      ghostty-hardware-gl = !((hm metal).programs.ghostty.settings ? env);
      git-identical = (hm vm).programs.git.settings == (hm metal).programs.git.settings;
      beets-identical =
        (hm vm).programs.beets.settings == (hm metal).programs.beets.settings;
      # Unison talks to the same server with the same options and ignores
      # everywhere; only the folders synchronised are a machine's own choice.
      unison-profile-identical = unisonWithoutPaths vm == unisonWithoutPaths metal;
      unison-paths = unisonPaths metal == (hostUnisonPaths.${name} or (unisonPaths vm));
      home-activation-identical =
        builtins.attrNames (hm vm).home.activation
        == builtins.attrNames (hm metal).home.activation;
      home-state-version-identical =
        (hm vm).home.stateVersion == (hm metal).home.stateVersion;

      # Same system behaviour.
      groups-identical = groups vm == groups metal;
      shell-identical = lib.getName vm.users.users.martin.shell
        == lib.getName metal.users.users.martin.shell;
      locale-identical = vm.i18n.defaultLocale == metal.i18n.defaultLocale
        && vm.time.timeZone == metal.time.timeZone
        && vm.services.xserver.xkb.options == metal.services.xserver.xkb.options;
      # The keyboard layout is the hardware's: the guest is typed on the
      # Mac's keyboard (British, Apple's arrangement), real hardware on a PC
      # keyboard in the US arrangement. Whichever it is, the desktop's input
      # source, the console and the keyd chords all agree with it.
      keyboard-layout-follows-hardware =
        [ vm.services.xserver.xkb.layout vm.services.xserver.xkb.variant ] == [ "gb" "mac" ]
        && [ metal.services.xserver.xkb.layout metal.services.xserver.xkb.variant ] == [ "us" "" ]
        && inputSources vm == onlyInputSource "gb+mac"
        && inputSources metal == onlyInputSource "us"
        && vm.console.keyMap == "uk" && metal.console.keyMap == "us";
      # Same chords everywhere (Ctrl+Shift+3 for £, Ctrl+4 for #), sent as
      # whatever each layout types that character with. The US layout has no
      # £ to send.
      keyd-chords-fit-the-layout =
        vm.services.keyd.keyboards.default.settings
          == { main = { }; "control+shift"."3" = "S-3"; control."4" = "G-3"; }
        && metal.services.keyd.keyboards.default.settings
          == { main = { }; control."4" = "S-3"; }
        && vm.services.keyd.keyboards.default.ids
          == metal.services.keyd.keyboards.default.ids;
      # Minus 127.0.0.2, which NixOS maps to each machine's own hostname.
      hosts-identical = removeAttrs vm.networking.hosts [ "127.0.0.2" ]
        == removeAttrs metal.networking.hosts [ "127.0.0.2" ];
      firewall-identical = vm.networking.firewall.allowedUDPPorts
        == metal.networking.firewall.allowedUDPPorts
        && vm.networking.firewall.trustedInterfaces
        == metal.networking.firewall.trustedInterfaces;
      u2f-identical = vm.security.pam.u2f.settings == metal.security.pam.u2f.settings;
      # espanso is the Wayland build, run as a declared user service, on
      # every machine (modules/nixos/espanso.nix).
      espanso-identical = metal.services.espanso.enable
        && vm.services.espanso.enable
        # For martin only (not the login screen's session).
        && builtins.all
          (cfg: cfg.systemd.user.services.espanso.unitConfig.ConditionGroup == "uinput")
          [ vm metal ]
        && (metal.services.espanso.package.waylandSupport or false)
        && (vm.services.espanso.package.waylandSupport or false);
      espanso-config-identical =
        builtins.all (n: homeFileText vm n == homeFileText metal n) espansoFiles;
      # (system.stateVersion is deliberately not compared: it records the
      # release each machine was first installed with, which may differ.)
      plymouth-identical = vm.boot.plymouth.theme == metal.boot.plymouth.theme;
      system-services-vm-only =
        only (enabledServices vm) (enabledServices metal) == vmOnlyServices;
      system-services-metal-only =
        withoutGpuDriver (only (enabledServices metal) (enabledServices vm))
        == sorted (metalOnlyServices ++ (quirkServices.${name} or [ ])
          ++ (hostServices.${name} or [ ]));
      dns-per-host = lib.hasPrefix "45.90.28.0#${metal.networking.hostName}-"
        (builtins.head metal.services.resolved.settings.Resolve.DNS);
    }
    # The first bare-metal machine: AMD CPU, NVIDIA card.
    // lib.optionalAttrs (name == "nixos-amd64") {
      amd-microcode = metal.hardware.cpu.amd.updateMicrocode;
      kvm = builtins.elem "kvm-amd" metal.boot.kernelModules;
      nvidia-driver = builtins.elem "nvidia" metal.services.xserver.videoDrivers;
      systemd-boot = metal.boot.loader.systemd-boot.enable;
    }
    # A dual-boot machine whose firmware starts GRUB. If this host went back
    # to systemd-boot, rebuilds would stop reaching the menu it boots from and
    # every reboot would land in a stale generation.
    // lib.optionalAttrs (name == "animal") {
      boots-with-grub =
        metal.boot.loader.grub.enable && !metal.boot.loader.systemd-boot.enable;
      # The same firmware boot entry the base install registered.
      grub-on-the-efi-partition = metal.boot.loader.efi.efiSysMountPoint == "/boot"
        && metal.boot.loader.efi.canTouchEfiVariables;
      other-systems-in-boot-menu = metal.boot.loader.grub.useOSProber;
      nvidia-open-module = metal.hardware.nvidia.open;
      # waldorf is the other Linux on this machine's own disks: it can never
      # be mounted from here, and trying held up every login.
      no-waldorf-mount = metal.sshfsMounts.exclude == [ "waldorf" ]
        && !(builtins.elem "sshfs-waldorf" (userServices metal));
      # The older home partition is mounted at boot, without
      # holding the boot up if the drive is missing — and nothing may create
      # or adjust its mountpoint, which once mounted is the volume's own root
      # directory (hosts/animal/central-home.nix has the story).
      central-home-mounted =
        let fs = metal.fileSystems."/home/martin/mounts/central_home"; in
        fs.fsType == "ext4"
        && lib.hasPrefix "/dev/disk/by-uuid/" fs.device
        && builtins.elem "nofail" fs.options
        && !(builtins.any (lib.hasInfix "/home/martin/mounts/central_home")
          metal.systemd.tmpfiles.rules);
      # ~/Documents, ~/Music, ~/Pictures and ~/Dropbox are linked onto it,
      # and only when it is actually mounted.
      central-home-folders-linked =
        let unit = (hm metal).systemd.user.services.central-home-links; in
        unit.Unit.ConditionPathIsMountPoint == "/home/martin/mounts/central_home"
        && unit.Install.WantedBy == [ "default.target" ];
      # The Dropbox client (hosts/animal/dropbox.nix) comes up with the
      # desktop, which is where its tray icon lives.
      dropbox-starts-with-the-desktop =
        let unit = (hm metal).systemd.user.services.dropbox or null; in
        unit != null
        && unit.Install.WantedBy == [ "graphical-session.target" ];
      # Its folder is the copy on the central home volume, so it runs only
      # with that volume mounted and once ~/Dropbox has been linked onto it
      # (tests/animal_dropbox_vm.nix tries what happens otherwise).
      dropbox-waits-for-its-folder =
        let unit = (hm metal).systemd.user.services.dropbox or null; in
        unit != null
        && unit.Unit.ConditionPathIsMountPoint == "/home/martin/mounts/central_home"
        && builtins.elem "central-home-links.service" (lib.toList unit.Unit.After);
      # Nothing else starts it: no launcher and no command, which would get
      # round that.
      dropbox-only-as-a-service =
        !(builtins.elem "dropbox" (systemPkgs metal ++ userPkgs metal ++ homePkgs metal));
      # Nor the desktop: the client writes itself a login entry, which would
      # start it with none of those conditions, so the entry is held off.
      dropbox-not-started-by-the-desktop =
        let entry = homeFileText metal ".config/autostart/dropbox.desktop"; in
        entry != null
        && builtins.elem "Hidden=true" (lib.splitString "\n" entry);
      # The 16TB drive (NTFS, shared with Windows) is mounted at boot, outside
      # /home/martin so that a service's own account can reach it, as martin's
      # to write to, and without holding the boot up when the drive is missing
      # or Windows has left it unmountable (hosts/animal/storage.nix).
      storage-volume-mounted =
        let fs = metal.fileSystems."/srv/storage" or null; in
        fs != null
        && fs.fsType == "ntfs3"
        && lib.hasPrefix "/dev/disk/by-uuid/" fs.device
        && builtins.elem "nofail" fs.options
        && builtins.elem "uid=1000" fs.options;
      # ...and found beside the other volumes in ~/mounts.
      storage-volume-linked-from-mounts = builtins.elem
        "L /home/martin/mounts/storage - - - - /srv/storage"
        metal.systemd.tmpfiles.rules;
      # Jellyfin serves the media library on that drive, so it runs only
      # with the drive mounted: started without it, it would find an empty
      # folder where the library was (hosts/animal/jellyfin.nix).
      jellyfin-waits-for-the-storage-volume =
        metal.services.jellyfin.enable
        && builtins.elem "/srv/storage" (lib.toList
          (metal.systemd.services.jellyfin.unitConfig.RequiresMountsFor or [ ]));
      # Its port is not opened to whatever network the machine is on: the
      # home network gets a rule of its own (tests/animal_jellyfin_vm.nix
      # tries it), and Tailscale is let in as it is for everything else.
      jellyfin-not-open-to-every-network =
        metal.services.jellyfin.enable
        && !metal.services.jellyfin.openFirewall
        && !(builtins.elem 8096 metal.networking.firewall.allowedTCPPorts)
        && builtins.elem metal.services.tailscale.interfaceName
          metal.networking.firewall.trustedInterfaces;
      # A language model, served by Ollama from the graphics card
      # (hosts/animal/ollama.nix): the build of Ollama that can use an NVIDIA
      # card, not the one that would run the model on the processor.
      ollama-runs-on-the-graphics-card =
        metal.services.ollama.enable
        && metal.services.ollama.package.outPath == host.pkgs.ollama-cuda.outPath;
      # The model it is there to serve, downloaded if it is not there yet.
      ollama-serves-qwen = metal.services.ollama.loadModels == [ "qwen3.8:latest" ];
      # Once loaded the model stays on the card, however long it sits unused.
      ollama-keeps-the-model-loaded =
        (metal.systemd.services.ollama.environment.OLLAMA_KEEP_ALIVE or null) == "-1";
      # The model's own context window (256K tokens) does not fit on the card
      # beside the model, so there is a smaller one, and all of it goes to
      # one request at a time rather than being divided between several.
      ollama-context-is-capped =
        let
          env = metal.systemd.services.ollama.environment or { };
          context = lib.toIntBase10 (env.OLLAMA_CONTEXT_LENGTH or "0");
        in
        context > 0 && context < 262144 && (env.OLLAMA_NUM_PARALLEL or null) == "1";
      # It listens for other machines, not just this one...
      ollama-listens-beyond-this-machine =
        metal.services.ollama.enable
        && !(builtins.elem metal.services.ollama.host [ "127.0.0.1" "localhost" "::1" "[::1]" ]);
      # ...but its port is not opened to whatever network the machine is on:
      # Tailscale is let in as it is for everything else, and that is all
      # (tests/animal_ollama_vm.nix tries it).
      ollama-not-open-to-every-network =
        metal.services.ollama.enable
        && !metal.services.ollama.openFirewall
        && !(builtins.elem metal.services.ollama.port
          metal.networking.firewall.allowedTCPPorts)
        && builtins.elem metal.services.tailscale.interfaceName
          metal.networking.firewall.trustedInterfaces;
      # Logging in over SSH takes a post-quantum key (hosts/animal/ssh.nix;
      # tests/animal_ssh_vm.nix tries it on a running system). No other kind
      # of key is on the list...
      ssh-login-keys-are-post-quantum =
        let keys = metal.users.users.martin.openssh.authorizedKeys.keys; in
        keys != [ ]
        && builtins.all (lib.hasPrefix "ssh-mldsa44-ed25519 ") keys;
      # ...and the list is the one in this repository: a key added by hand
      # to ~/.ssh/authorized_keys opens nothing.
      ssh-login-keys-from-this-repository-only =
        !metal.services.openssh.authorizedKeysInHomedir;
      # Nor would any other kind be accepted if it were on the list.
      ssh-accepts-post-quantum-keys-only =
        (metal.services.openssh.settings.PubkeyAcceptedAlgorithms or null)
        == "ssh-mldsa44-ed25519";
      # The machine proves who it is with a post-quantum key as well, and
      # with no other.
      ssh-host-keys-are-post-quantum =
        let keys = metal.services.openssh.hostKeys; in
        keys != [ ]
        && builtins.all (key: key.type == "mldsa44-ed25519") keys;
      # And the session's own keys are agreed by an exchange with a
      # post-quantum half, with no older exchange to fall back on.
      ssh-key-exchange-is-post-quantum =
        let exchanges = metal.services.openssh.settings.KexAlgorithms; in
        exchanges != [ ]
        && builtins.all
          (e: lib.hasPrefix "mlkem768" e || lib.hasPrefix "sntrup761" e)
          exchanges;
      # PCIe link power saving stays off, as on this machine's Ubuntu install
      # (hosts/animal/default.nix has the story).
      pcie-links-stay-awake =
        builtins.elem "pcie_aspm.policy=performance" metal.boot.kernelParams;
      # Nor do the NVMe drives put themselves into their own idle states: the
      # root drive vanished on a boot where the links were already held awake.
      nvme-drives-stay-awake =
        builtins.elem "nvme_core.default_ps_max_latency_us=0" metal.boot.kernelParams;
      # The login screen is told which of the three monitors is primary.
      login-screen-monitor-layout = metal.environment.etc ? "xdg/monitors.xml";
    };
in
vmChecks
// lib.concatMapAttrs
  (name: cfg: lib.mapAttrs' (check: lib.nameValuePair "${name}: ${check}")
    (immurokChecks cfg // gpgfrontendChecks cfg // phpChecks cfg // unisonChecks cfg
      // espansoChecks cfg
      // kernelChecks name))
  everyHost
// lib.concatMapAttrs
  (name: host: lib.mapAttrs' (check: lib.nameValuePair "${name}: ${check}")
    (metalChecks name host))
  metalHosts
# Shares mounted from a private file (modules/nixos/cifs-shares).
// import ./cifs_shares.nix { inherit flake lib; }
# Wispr Flow, on the machines upstream builds it for (modules/nixos/wispr-flow).
// import ./wispr_flow.nix { inherit flake lib; }
# The NAS boxes: devices file, program and commands (home/martin/nas.nix).
// import ./nas_boxes.nix { inherit flake lib; }
# The API the NAS boxes' commands ask, and the proxy in front of it
# (hosts/animal/nas-api.nix, hosts/animal/traefik.nix).
// import ./nas_api.nix { inherit flake lib; }
