# GNOME / dconf settings, migrated from the previous `dconf dump /` backup.
#
# Generated with dconf2nix from ~/dotfiles/gnome/gnome_settings_backup.ini, then
# pruned of noise that shouldn't be pinned declaratively:
#   - leftover Budgie desktop config (com/solus-project, org/buddiesofbudgie)
#   - the app-grid layout (org/gnome/shell app-picker-layout) and xsettings
#     overrides (rebuilt by GNOME from installed apps)
#   - transient state: run-dialog command-history, welcome-dialog / donation
#     reminder timestamps, and the VM-specific dash-to-dock monitor pin
#
# Requires the dash-to-dock, appindicator and clipboard-indicator extension
# packages (installed via users.martin.packages).
# Re-dump and regenerate if you want to capture new GNOME tweaks.
{ lib, osConfig, ... }:

with lib.hm.gvariant;

let
  # The system's keyboard layout (modules/nixos/desktop.nix) as GNOME names an
  # input source: the layout, then "+variant" if there is one.
  xkb = osConfig.services.xserver.xkb;
  inputSource = xkb.layout + lib.optionalString (xkb.variant != "") "+${xkb.variant}";
in
{
  # Pin the display to 1440x900. GNOME stores monitor configuration in
  # ~/.config/monitors.xml (not dconf), keyed to the Virtual-1 connector.
  #
  # Only on the Parallels guest (and the QEMU test VM, which sets the same
  # file in modules/nixos/vm.nix). On real hardware the file has to stay
  # GNOME's own: Settings → Displays writes the layout of the actual monitors
  # to it, and a store symlink there would be replaced by that write and then
  # collide with Home Manager's backup on the following rebuild.
  xdg.configFile."monitors.xml" = lib.mkIf osConfig.hardware.parallels.enable {
    source = ./gnome/monitors.xml;
  };

  dconf.settings = {
    "de/wagnermartin/Plattenalbum" = {
      height = 650;
      host = "raspberrypi";
      manual-connection = true;
      maximize = false;
      mpris = false;
      width = 870;
    };

    "io/github/htkhiem/Euphonica" = {
      background-portal-available = true;
    };

    "io/github/htkhiem/Euphonica/client" = {
      mpd-fifo-format = "44100:16:2";
      mpd-host = "raspberrypi";
      mpd-port = mkUint32 6600;
      pipewire-last-device = "";
    };

    "io/github/htkhiem/Euphonica/metaprovider/lrclib" = {
      enabled = true;
    };

    "io/github/htkhiem/Euphonica/metaprovider/musicbrainz" = {
      enabled = true;
    };

    "io/github/htkhiem/Euphonica/player" = {
      visualizer-fft-samples = mkUint32 512;
      visualizer-fps = mkUint32 30;
      visualizer-spectrum-bins = mkUint32 10;
    };

    "io/github/htkhiem/Euphonica/state" = {
      autostart = false;
      last-window-height = 640;
      last-window-width = 600;
      run-in-background = false;
    };

    "io/github/htkhiem/Euphonica/ui" = {
      bg-opacity = 0.36;
      use-album-art-as-bg = true;
      use-visualizer = false;
      visualizer-bottom-opacity = 0.0;
      visualizer-scale = 1.0;
      visualizer-top-opacity = 0.75;
    };

    "org/gnome/Console" = {
      last-window-maximised = false;
      last-window-size = mkTuple [ 732 528 ];
      theme = "day";
    };

    "org/gnome/Music" = {
      window-maximized = true;
    };

    "org/gnome/baobab/ui" = {
      is-maximized = false;
      window-size = mkTuple [ 960 600 ];
    };

    "org/gnome/calculator" = {
      base = 10;
      button-mode = "basic";
      source-units = [ "degree" ];
      target-units = [ "radian" ];
      unit-category = "angle";
      window-maximized = false;
      window-size = mkTuple [ 360 616 ];
    };

    "org/gnome/control-center" = {
      last-panel = "keyboard";
      window-state = mkTuple [ 980 640 true ];
    };

    "org/gnome/desktop/app-folders" = {
      folder-children = [ "System" "Utilities" "YaST" "Pardus" ];
    };

    "org/gnome/desktop/app-folders/folders/Pardus" = {
      categories = [ "X-Pardus-Apps" ];
      name = "X-Pardus-Apps.directory";
      translate = true;
    };

    "org/gnome/desktop/app-folders/folders/System" = {
      apps = [ "org.gnome.baobab.desktop" "org.gnome.DiskUtility.desktop" "org.gnome.Logs.desktop" "org.gnome.SystemMonitor.desktop" ];
      name = "X-GNOME-Shell-System.directory";
      translate = true;
    };

    "org/gnome/desktop/app-folders/folders/Utilities" = {
      apps = [ "org.gnome.Decibels.desktop" "org.gnome.Connections.desktop" "org.gnome.Papers.desktop" "org.gnome.font-viewer.desktop" "org.gnome.Loupe.desktop" "org.gnome.seahorse.Application.desktop" ];
      name = "X-GNOME-Shell-Utilities.directory";
      translate = true;
    };

    "org/gnome/desktop/app-folders/folders/YaST" = {
      categories = [ "X-SuSE-YaST" ];
      name = "suse-yast.directory";
      translate = true;
    };

    "org/gnome/desktop/background" = {
      color-shading-type = "solid";
      picture-options = "zoom";
      picture-uri = "file:///run/current-system/sw/share/backgrounds/gnome/sheet-l.jxl";
      picture-uri-dark = "file:///run/current-system/sw/share/backgrounds/gnome/sheet-d.jxl";
      primary-color = "#1a5fb4";
      secondary-color = "#000000";
    };

    "org/gnome/desktop/break-reminders/eyesight" = {
      play-sound = true;
    };

    "org/gnome/desktop/break-reminders/movement" = {
      duration-seconds = mkUint32 300;
      interval-seconds = mkUint32 1800;
      play-sound = true;
    };

    # Home Manager writes these settings back at every login, so a layout
    # picked in Settings → Keyboard lasts only until the next one. The layout
    # is therefore taken from the system's, which differs by machine.
    "org/gnome/desktop/input-sources" = {
      sources = [ (mkTuple [ "xkb" inputSource ]) ];
      xkb-options = [];
    };

    "org/gnome/desktop/interface" = {
      color-scheme = "prefer-light";
      # The "Mono" Nerd Font variant forces single-width glyphs; the non-Mono
      # variant's double-width icons make VTE inflate every cell, spacing all
      # text far apart. Mono keeps normal terminal metrics and still has icons.
      monospace-font-name = "CaskaydiaCove Nerd Font Mono 11";
    };

    "org/gnome/desktop/notifications" = {
      application-children = [ "org-gnome-console" "firefox" "gnome-about-panel" "org-gnome-baobab" "sublime-text" "io-github-htkhiem-euphonica" "de-wagnermartin-plattenalbum" ];
    };

    "org/gnome/desktop/notifications/application/de-wagnermartin-plattenalbum" = {
      application-id = "de.wagnermartin.Plattenalbum.desktop";
    };

    "org/gnome/desktop/notifications/application/firefox" = {
      application-id = "firefox.desktop";
    };

    "org/gnome/desktop/notifications/application/gnome-about-panel" = {
      application-id = "gnome-about-panel.desktop";
    };

    "org/gnome/desktop/notifications/application/io-github-htkhiem-euphonica" = {
      application-id = "io.github.htkhiem.Euphonica.desktop";
    };

    "org/gnome/desktop/notifications/application/org-gnome-baobab" = {
      application-id = "org.gnome.baobab.desktop";
    };

    "org/gnome/desktop/notifications/application/org-gnome-console" = {
      application-id = "org.gnome.Console.desktop";
    };

    "org/gnome/desktop/notifications/application/sublime-text" = {
      application-id = "sublime_text.desktop";
    };

    "org/gnome/desktop/peripherals/keyboard" = {
      numlock-state = false;
    };

    "org/gnome/desktop/peripherals/touchpad" = {
      two-finger-scrolling-enabled = true;
    };

    "org/gnome/desktop/screensaver" = {
      color-shading-type = "solid";
      picture-options = "zoom";
      picture-uri = "file:///run/current-system/sw/share/backgrounds/gnome/sheet-l.jxl";
      primary-color = "#1a5fb4";
      secondary-color = "#000000";
    };

    "org/gnome/desktop/wm/keybindings" = {
      switch-applications = [];
      switch-applications-backward = [];
      switch-windows = [ "<Alt>Tab" ];
      switch-windows-backward = [ "<Shift><Alt>Tab" ];
    };

    "org/gnome/desktop/wm/preferences" = {
      button-layout = "appmenu:minimize,maximize,close";
    };

    "org/gnome/epiphany/state" = {
      is-maximized = true;
      window-size = mkTuple [ 1024 736 ];
    };

    "org/gnome/nautilus/preferences" = {
      migrated-gtk-settings = true;
      # Keep Nautilus's per-file work (thumbnailing, item counts,
      # type-ahead recursive search) off network filesystems. These are
      # the upstream defaults, pinned here so they cannot drift: GLib
      # classifies fuse.sshfs as remote, so 'local-only' exempts the
      # sshfs mounts under ~/mounts while leaving local files alone.
      show-image-thumbnails = "local-only";
      show-directory-item-counts = "local-only";
      recursive-search = "local-only";
    };

    "org/gnome/nautilus/window-state" = {
      initial-size = mkTuple [ 890 550 ];
    };

    # Rhythmbox plugins. The one that matters is audioscrobbler — the
    # Last.fm/Libre.fm scrobbling plugin; the rest reproduce the stock
    # first-run set, because Rhythmbox only auto-enables plugins it has never
    # seen before (seen-plugins), so relying on that is fragile once any
    # per-user state exists. Pinning the key keeps the set stable across
    # rebuilds. Builtin plugins (mpris, audiocd, generic-player, iradio,
    # android, power-manager) load unconditionally and don't belong here.
    # Logging in to Last.fm remains interactive per-user state (plugin
    # preferences → Log in; the session key lands outside this repo).
    "org/gnome/rhythmbox/plugins" = {
      active-plugins = [
        "artsearch"
        "audioscrobbler"
        "cd-recorder"
        "dbus-media-server"
        "ipod"
        "mtpdevice"
        "notification"
      ];
    };

    "org/gnome/settings-daemon/plugins/color" = {
      night-light-schedule-automatic = false;
    };

    "org/gnome/shell" = {
      # appindicator restores a tray area in the top bar: GNOME Shell dropped
      # legacy status icons, so without it apps like Bitwarden have no tray
      # icon at all (and "close/start to tray" leaves no way to reopen them).
      #
      # clipboard-indicator is the clipboard-history menu in the top bar
      # (Ctrl+F9 opens it; Ctrl+F11/F12 cycle entries; Ctrl+F8 toggles
      # private mode). Pure GJS, so it needs no daemon. It replaced GPaste,
      # whose nixpkgs build (45.5, GTK 3, two GNOME releases behind) could no
      # longer grab its shortcuts on GNOME 50 and fell over when an entry was
      # clicked.
      #
      # wispr-flow is the helper Wispr Flow pastes its dictation through
      # (wispr-flow.nix). The app adds itself to this list, but the list is
      # declared here, so its addition would be gone again at the next
      # rebuild. It is listed on every machine to keep the desktops alike:
      # where the app is not installed there is no such extension, and a
      # name with nothing behind it is ignored.
      enabled-extensions = [ "dash-to-dock@micxgx.gmail.com" "appindicatorsupport@rgcjonas.gmail.com" "clipboard-indicator@tudmotu.com" "wispr-flow@wispr.ai" ];
      favorite-apps = [ "thunderbird.desktop" "signal.desktop" "org.telegram.desktop" "firefox.desktop" "chromium-browser.desktop" "torbrowser.desktop" "org.gnome.Rhythmbox3.desktop" "org.gnome.Nautilus.desktop" "com.mitchellh.ghostty.desktop" "com.mitchellh.ghostty.plain.desktop" "bitwarden.desktop" "webstorm.desktop" "phpstorm.desktop" "pycharm.desktop" "sublime_text.desktop" "zotero.desktop" "calc.desktop" "writer.desktop" "gimp.desktop"];
    };

    "org/gnome/shell/extensions/dash-to-dock" = {
      autohide = true;
      autohide-in-fullscreen = false;
      background-opacity = 0.8;
      dash-max-icon-size = 32;
      dock-position = "BOTTOM";
      height-fraction = 1.0;
      icon-size-fixed = true;
      intellihide-mode = "FOCUS_APPLICATION_WINDOWS";
      preview-size-scale = 1.0;
      require-pressure-to-show = false;
    };

    "org/gnome/shell/world-clocks" = {
      locations = [];
    };

    "org/gtk/settings/file-chooser" = {
      date-format = "regular";
      location-mode = "path-bar";
      show-hidden = false;
      show-size-column = true;
      show-type-column = true;
      sidebar-width = 167;
      sort-column = "name";
      sort-directories-first = false;
      sort-order = "ascending";
      type-format = "category";
      window-position = mkTuple [ 26 23 ];
      window-size = mkTuple [ 1024 641 ];
    };

  };
}
