# Checks for Wispr Flow, the voice dictation app (modules/nixos/wispr-flow,
# home/martin/wispr-flow.nix).
#
# Part of tests/hosts.nix, so scripts/check_hosts.sh runs them. Upstream
# publishes the app for x86_64 only, so every check has two sides: a machine
# with that processor has all of it, and any other has none of it.
{ flake, lib }:

let
  # A check that cannot be evaluated has failed, not stopped the run.
  holds = e: let r = builtins.tryEval e; in r.success && r.value;

  # The build scripts/update.sh keeps current.
  pin = lib.importJSON ../modules/nixos/wispr-flow/pin.json;

  hm = cfg: cfg.home-manager.users.martin;
  isX86 = cfg: cfg.nixpkgs.hostPlatform.system == "x86_64-linux";

  installed = cfg: builtins.filter (p: lib.getName p == "wispr-flow")
    cfg.environment.systemPackages;

  # Looked up by where a file lands in the home directory.
  homeFile = cfg: target:
    lib.findFirst (f: f.enable && f.target == target) null
      (builtins.attrValues (hm cfg).home.file);
  # The app's own names for its login entry and its GNOME Shell extension.
  loginEntry = ".config/autostart/ai.wispr.Flow.desktop";
  extensionUuid = "wispr-flow@wispr.ai";
  extensionDir = ".local/share/gnome-shell/extensions/${extensionUuid}";
  menuEntry = ".local/share/applications/ai.wispr.Flow.desktop";

  execLine = text: lib.findFirst (lib.hasPrefix "Exec=") null (lib.splitString "\n" text);

  pinChecks = {
    wispr-flow-pin-names-a-release =
      builtins.match "[0-9]+\\.[0-9]+\\.[0-9]+" pin.version != null
      && pin.version != "0.0.0";
    wispr-flow-pin-has-a-sha256 = lib.hasPrefix "sha256-" pin.hash
      && builtins.stringLength pin.hash == 51;
  };

  hostChecks = cfg:
    let
      found = installed cfg;
      package = builtins.head found;
      entry = homeFile cfg loginEntry;
      extension = homeFile cfg extensionDir;
      menu = homeFile cfg menuEntry;
      # Only type errors escape `holds`, so nothing below looks inside a
      # package or a file that is not there.
      whenInstalled = check: found != [ ] && check;
    in
    if isX86 cfg then {
      wispr-flow-installed = builtins.length found == 1;
      # What is installed is the build the pin file names, from upstream.
      wispr-flow-is-the-pinned-build = whenInstalled (package.version == pin.version
        && package.src.outputHash == pin.hash
        && lib.hasPrefix "https://dl.wisprflow.com/" package.src.url
        && lib.hasInfix pin.version package.src.url);
      wispr-flow-not-for-other-processors =
        whenInstalled (package.meta.platforms == [ "x86_64-linux" ]);
      # Logging in starts the installed program, and tells it that it was a
      # login start (so it stays in the tray rather than opening its window).
      wispr-flow-starts-at-login = whenInstalled (entry != null
        && execLine entry.text == "Exec=${package}/bin/wispr-flow --opened-at-login");
      # The home directory's menu entry is the installed build's real one.
      # With none there the app writes a hidden placeholder in its place,
      # which would take the app out of the menu.
      wispr-flow-menu-entry-is-the-installed-builds = whenInstalled (menu != null
        && "${menu.source}" == "${package}/share/applications/ai.wispr.Flow.desktop");
      # The extension the app pastes through is the installed build's own,
      # and the desktop is told to load it.
      wispr-flow-extension-is-the-installed-builds = whenInstalled (extension != null
        && "${extension.source}"
          == "${package}/share/gnome-shell/extensions/${extensionUuid}");
      # (The setting is a GVariant value; its text form lists the names.)
      wispr-flow-extension-enabled = lib.hasInfix "'${extensionUuid}'"
        (toString (hm cfg).dconf.settings."org/gnome/shell".enabled-extensions);
    } else {
      wispr-flow-not-installed = found == [ ];
      wispr-flow-no-login-entry = homeFile cfg loginEntry == null;
      wispr-flow-no-extension = homeFile cfg extensionDir == null;
      wispr-flow-no-menu-entry = homeFile cfg menuEntry == null;
    };
in
lib.mapAttrs (_: holds) pinChecks
// lib.concatMapAttrs
  (name: host: lib.mapAttrs' (check: value: lib.nameValuePair "${name}: ${check}" (holds value))
    (hostChecks host.config))
  flake.nixosConfigurations
