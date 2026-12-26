# Wispr Flow, wrapped from upstream's AppImage. See ./default.nix for what it
# is and how the rest of the system is arranged around it.
#
# The version and hash are read from ./pin.json, which scripts/update.sh
# rewrites when upstream publishes a new build (scripts/update_wispr_flow.sh
# has the details). Nothing else here changes from one build to the next.
{ lib, appimageTools, fetchurl }:

let
  pname = "wispr-flow";
  pin = lib.importJSON ./pin.json;
  inherit (pin) version;

  src = fetchurl {
    url = "https://dl.wisprflow.com/wispr-flow/linux/x64/WisprFlow-${version}-x64.AppImage";
    inherit (pin) hash;
  };
  appimageContents = appimageTools.extract { inherit pname version src; };

  extension = "wispr-flow@wispr.ai";
in
appimageTools.wrapType2 {
  inherit pname version src;

  # Programs the app runs by name. Most are on a GNOME session's PATH
  # already, which the app's environment keeps; listing them means it does
  # not depend on that.
  extraPkgs = pkgs: with pkgs; [
    glib # gsettings (its shortcuts, the extension switch), gdbus (tray, its own bus name)
    wl-clipboard # wl-copy, wl-paste
    xdg-utils # xdg-open: the sign-in page
    libnotify # notify-send
    pulseaudio # pactl, parec: finding and reading the microphone
    pipewire # pw-record, pw-dump, pw-cli
    wireplumber # wpctl
    procps # pgrep: its start script sweeps up its own leftovers
    # Not here: wtype, which the app would type with on other Wayland
    # desktops. GNOME does not implement the protocol it needs; under GNOME
    # the app pastes through its Shell extension instead.
  ];

  extraInstallCommands = ''
    # The menu entry, as the image has it, started through the wrapper
    # rather than the image's own AppRun. It carries the wispr-flow:// link
    # type the browser hands back to the app after signing in.
    #
    # The wrapper is named by its full path. The desktop portal, which the
    # app registers its shortcuts with, accepts an application only if the
    # program in its menu entry can be found, and a full path can be found
    # whatever PATH the portal happens to run with.
    install -Dm444 ${appimageContents}/ai.wispr.Flow.desktop \
      $out/share/applications/ai.wispr.Flow.desktop
    substituteInPlace $out/share/applications/ai.wispr.Flow.desktop \
      --replace-fail 'Exec=AppRun' "Exec=$out/bin/wispr-flow"

    mkdir -p $out/share/icons
    cp -r ${appimageContents}/usr/share/icons/. $out/share/icons/

    # The GNOME Shell extension the app pastes through, where the desktop
    # looks for extensions. home/martin/wispr-flow.nix links it into the
    # home directory, which is where the app expects its copy.
    mkdir -p $out/share/gnome-shell/extensions
    cp -r ${appimageContents}/resources/gnome-extension/${extension} \
      $out/share/gnome-shell/extensions/${extension}
    test -f $out/share/gnome-shell/extensions/${extension}/metadata.json
  '';

  meta = {
    description = "Voice dictation into any application";
    homepage = "https://wisprflow.ai";
    license = lib.licenses.unfree;
    mainProgram = "wispr-flow";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
