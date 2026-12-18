# System-wide packages and package-related activation.
{ config, pkgs, inputs, lib, ... }:

let
  # A pkgs instance that permits the insecure packages some apps depend on:
  # Sublime Text needs OpenSSL 1.1. Scoped here so the exception never leaks
  # into the system-wide pkgs. (Bitwarden's desktop app lived here too while
  # it shipped an EOL Electron; it moved back to the regular pkgs once
  # nixpkgs rebuilt it against a supported one.)
  pkgs-insecure = import inputs.nixpkgs {
    inherit (pkgs.stdenv.hostPlatform) system;
    config = {
      allowUnfree = true;
      permittedInsecurePackages = [
        "openssl-1.1.1w"
      ];
    };
  };

  # The package set PHP comes from: the nixos-26.11 branch (the nixpkgs-php
  # input, see flake.nix), since PHP 8.6 is not in the 26.05 branch the rest
  # of the system is built from. Only the two PHP lines below use it. They
  # bring that branch's own copies of the libraries PHP links against, which
  # sit beside the system's in the store and affect nothing else.
  pkgs-php = inputs.nixpkgs-php.legacyPackages.${pkgs.stdenv.hostPlatform.system};

  # Tor Browser only exists upstream as official stable binaries for
  # x86_64/i686 Linux. On the aarch64 host we use the Tor Project's official
  # *nightly* aarch64 build: running the x86_64 stable through QEMU user-mode
  # emulation was tried first and proved unusably slow. The overrideAttrs
  # reuses the whole nixpkgs derivation (autoPatchelf, preference lockdown,
  # wrapper, desktop entry) and only swaps in the nightly tarball, whose
  # sha256 was cross-checked against the published
  # sha256sums-unsigned-build.txt. Nightly date directories eventually rotate
  # off the server, so the pinned URL goes stale — rebuilds keep working from
  # the tarball already in the store until a garbage-collect evicts it. To
  # bump: pick a recent date from
  # https://nightlies.tbb.torproject.org/nightly-builds/tor-browser-builds/
  # and refresh tbbNightly + hash (`nix store prefetch-file <url>`). Beware:
  # the local network filter MITM-blocks *.torproject.org (FortiGate "Web
  # Filter Violation" page), so downloading needs an unfiltered route. If
  # upstream ever ships stable aarch64-linux builds (check tor-browser's
  # meta.platforms after a nixpkgs bump), delete all this and use
  # pkgs.tor-browser directly.
  tbbNightly = "tbb-nightly.2026.08.18";
  tor-browser' =
    if pkgs.stdenv.hostPlatform.isx86_64
    then pkgs.tor-browser
    else
      pkgs.tor-browser.overrideAttrs (old: {
        version = tbbNightly;
        src = pkgs.fetchurl {
          url = "https://nightlies.tbb.torproject.org/nightly-builds/tor-browser-builds/${tbbNightly}/nightly-linux-aarch64/tor-browser-linux-aarch64-${tbbNightly}.tar.xz";
          hash = "sha256-aNTTFlxNo7AHyWurt2w++LRZ7oXfzfIUVn8g+pcb7cQ=";
        };
        # The nightly bundle layout moved TorBrowser/Data/Tor/* (torrc-defaults,
        # geoip) into TorBrowser/Tor/*; retarget the inherited build script.
        buildPhase =
          builtins.replaceStrings
            [ "TorBrowser/Data/Tor/" ]
            [ "TorBrowser/Tor/" ]
            old.buildPhase;
        meta = old.meta // {
          platforms = old.meta.platforms ++ [ "aarch64-linux" ];
        };
      });

  # commonmeta: CLI to convert scholarly metadata between formats (Crossref,
  # DataCite, Schema.org, CSL, …). Not in nixpkgs, so we build it from the
  # pinned upstream release. Refresh on bump: set vendorHash to lib.fakeHash,
  # rebuild, and copy the reported hash back.
  commonmeta = pkgs.buildGoModule rec {
    pname = "commonmeta";
    version = "0.35.2";

    src = pkgs.fetchFromGitHub {
      owner = "front-matter";
      repo = "commonmeta";
      rev = "v${version}";
      hash = "sha256-solx6gVY77FoMMeSv7Sf3ccSIhhTMRjSH/PnDbVNavk=";
    };

    vendorHash = "sha256-gzEnypW5VD9q3v+1zbI55e2mNIwz4mA0M9W6oh1SX5Y=";

    # Upstream tests reach the network and diff against live-service fixtures.
    doCheck = false;

    meta = {
      description = "Convert scholarly metadata between formats";
      homepage = "https://github.com/front-matter/commonmeta";
      license = lib.licenses.mit;
      mainProgram = "commonmeta";
    };
  };

  # sequoia-cli: publishes Standard.site blog documents to the AT Protocol
  # (https://sequoia.pub). Distributed only on npm, not in nixpkgs. The
  # published tarball is a single self-contained `bun build` bundle (all deps
  # inlined, no node_modules, no native/postinstall steps), so we just fetch it
  # and wrap it with node. xdg-utils is on PATH so `sequoia login` can open a
  # browser for OAuth. Refresh on bump: update version + hash (via
  # `nix store prefetch-file <tarball-url>`).
  sequoia-cli = pkgs.stdenvNoCC.mkDerivation rec {
    pname = "sequoia-cli";
    version = "0.5.7";

    src = pkgs.fetchurl {
      url = "https://registry.npmjs.org/sequoia-cli/-/sequoia-cli-${version}.tgz";
      hash = "sha256-z2gUEKAIfU/IY9y8lcTgwIhex4g8E7lLIRV2Bqgc+hM=";
    };

    nativeBuildInputs = [ pkgs.makeWrapper ];

    installPhase = ''
      runHook preInstall
      mkdir -p "$out/lib/sequoia-cli"
      cp -r dist package.json README.md "$out/lib/sequoia-cli/"
      makeWrapper ${pkgs.nodejs}/bin/node "$out/bin/sequoia" \
        --add-flags "$out/lib/sequoia-cli/dist/index.js" \
        --prefix PATH : ${lib.makeBinPath [ pkgs.xdg-utils ]}
      runHook postInstall
    '';

    meta = {
      description = "Publish Standard.site documents to the AT Protocol";
      homepage = "https://sequoia.pub";
      mainProgram = "sequoia";
    };
  };

  # holos: Electron desktop client for holos.social. Not in nixpkgs — the
  # nixpkgs `holos` attribute is the unrelated holos.run platform CLI. Upstream
  # ships binaries only (https://holos.social/download), with separate builds
  # per architecture: the plain AppImage is x64 (for the bare-metal amd64
  # host), the -arm64 one covers the aarch64 VM. wrapType2 runs the AppImage's
  # payload in an FHS env; the desktop entry and icon are copied out of the
  # image so GNOME can launch and pin it. Refresh on bump: update version and
  # BOTH hashes (`nix store prefetch-file <url>`).
  holos =
    let
      pname = "holos";
      version = "1.15.0";
      src =
        if pkgs.stdenv.hostPlatform.isx86_64
        then
          pkgs.fetchurl
            {
              url = "https://files.fedilab.app/holos-desktop/Holos-${version}.AppImage";
              hash = "sha256-Z0WEQHOsnAI3TporuM7ADsA6x68nNNnbPW2grLmDVkA=";
            }
        else
          pkgs.fetchurl {
            url = "https://files.fedilab.app/holos-desktop/Holos-${version}-arm64.AppImage";
            hash = "sha256-BVjOviokCTuEUcaEX1Ib2Uu11XOMMIZYxcGnXXKsBl8=";
          };
      appimageContents = pkgs.appimageTools.extract { inherit pname version src; };
    in
    pkgs.appimageTools.wrapType2 {
      inherit pname version src;
      # Keep upstream's Exec flags (--no-sandbox %U) but point it at the
      # wrapper binary instead of the AppImage-internal AppRun.
      extraInstallCommands = ''
        install -Dm444 ${appimageContents}/holos.desktop \
          "$out/share/applications/holos.desktop"
        substituteInPlace "$out/share/applications/holos.desktop" \
          --replace-fail 'Exec=AppRun' 'Exec=holos'
        install -Dm444 \
          ${appimageContents}/usr/share/icons/hicolor/1024x1024/apps/holos.png \
          "$out/share/icons/hicolor/1024x1024/apps/holos.png"
      '';
      meta = {
        description = "Desktop client for holos.social";
        homepage = "https://holos.social";
        mainProgram = "holos";
        platforms = [ "x86_64-linux" "aarch64-linux" ];
      };
    };

  # GpgFrontend: graphical front-end to GnuPG (https://gpgfrontend.bktus.com).
  # Not in nixpkgs: the packaging PR (NixOS/nixpkgs#259832) has been open
  # since 2023, and a source build now means vendoring Rust crates and seven
  # git submodules inside a CMake project. Upstream publishes an AppImage for
  # each architecture instead, signed with the maintainer's OpenPGP key, so
  # this wraps those, as holos does above. The image brings its own Qt and
  # GpgME but no GnuPG: it drives the system's gpg and gpg-agent
  # (security.nix), so it sees the same keyring and YubiKey as the terminal.
  # The image leaves out Qt's Wayland shell plugins, so under GNOME it runs
  # through XWayland: Qt tries Wayland, says so on stderr, and falls back by
  # itself. Should a later image include them, nothing here needs changing.
  #
  # Refresh on bump: update version and BOTH hashes. A hash only says the
  # file is the one that was pinned, so check the signature of each download
  # before pinning it; the key's fingerprint is on upstream's "Verify Your
  # Download" page (12F7E8858CF15BEC9975FF3C5CA3DA246843FD03 since v2.1.5):
  #   gpg --verify GpgFrontend-<version>-linux-<arch>.AppImage.sig \
  #     GpgFrontend-<version>-linux-<arch>.AppImage
  #   nix hash file --sri GpgFrontend-<version>-linux-<arch>.AppImage
  # Both 2.2.6 images were checked this way.
  gpgfrontend =
    let
      pname = "gpgfrontend";
      version = "2.2.6";
      arch = pkgs.stdenv.hostPlatform.uname.processor;
      src = pkgs.fetchurl {
        url = "https://github.com/saturneric/GpgFrontend/releases/download/v${version}/GpgFrontend-${version}-linux-${arch}.AppImage";
        hash = {
          x86_64 = "sha256-JvF5FbvVKWtZZZF5OvMJWtt+Ja7UU7qe0wxLkNLF/EY=";
          aarch64 = "sha256-e89fx4fzRwn+8jFyG/RqoKjzqSA69M+TFEJ4AkfHdxw=";
        }.${arch};
      };
      appimageContents = pkgs.appimageTools.extract { inherit pname version src; };
    in
    pkgs.appimageTools.wrapType2 {
      inherit pname version src;
      # The desktop entry already says `Exec=gpgfrontend %f`, which is the
      # wrapper's name, so it is copied as it is, with its icons and the MIME
      # type for the app's own profile files.
      extraInstallCommands = ''
        for dir in applications icons mime metainfo; do
          mkdir -p "$out/share/$dir"
          cp -r ${appimageContents}/usr/share/$dir/. "$out/share/$dir/"
        done
      '';
      meta = {
        description = "Graphical front-end to GnuPG";
        homepage = "https://gpgfrontend.bktus.com";
        license = lib.licenses.gpl3Plus;
        mainProgram = "gpgfrontend";
        platforms = [ "x86_64-linux" "aarch64-linux" ];
        sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
      };
    };
in
{
  environment.systemPackages = with pkgs; [
    # --- Tools to mount userspace devices ---
    sshfs                    # SSH filesystem mount
    fuse                     # Filesystems in Userspace

    # --- Core command-line utilities ---
    wget                     # HTTP(S) file downloader
    curl                     # Multi-protocol data-transfer tool
    nano                     # Lightweight terminal text editor
    jq                       # Command-line JSON processor
    net-tools                # Legacy net utilities (ifconfig, netstat, …)
    expect                   # Scripts interactive command-line programs
    libargon2                # Argon2 password hashing (CLI + library)

    # --- Terminal / shell enhancements ---
    eza                      # Modern `ls` replacement
    btop                     # Resource monitor (CPU / memory / network)
    zellij                   # Terminal multiplexer
    fastfetch                # System information fetch tool
    byobu                    # Terminal multiplexer
    tmux                     # Terminal multiplexer

    # --- File sync & dotfile management ---
    rsync                    # Fast incremental file copying / backup
    unison                   # Bidirectional file synchroniser
    stow                     # Symlink farm manager for dotfiles

    # --- Editors & IDEs ---
    jetbrains.pycharm        # Python IDE
    jetbrains.phpstorm       # PHP IDE
    jetbrains.webstorm       # JavaScript / web IDE
    pkgs-insecure.sublime4   # Sublime Text (needs OpenSSL 1.1, see pkgs-insecure)
    obsidian                 # Note-taking app
    # Markdown preview to sit beside Sublime: inlyne re-renders the file on
    # every save, is a native (Rust/wgpu) app rather than an Electron one, and
    # is the default opener for .md files (home/martin/markdown-preview.nix).
    # Moji (Electron) was tried first and crashed; Apostrophe only offers a
    # reload prompt when the file changes on disk, so it suits editing in
    # itself rather than previewing edits made elsewhere.
    inlyne                   # Markdown viewer with live reload

    # --- Development tooling ---
    jdk                      # Java Development Kit
    uv                       # Fast Python package / project manager
    bundler                  # Ruby dependency manager
    # PHP is pinned to the php86 attribute rather than nixpkgs' default `php`
    # alias (8.4 at the time of writing), so the version is explicit here.
    # Composer must come from the matching phpNNPackages set so it runs on
    # the same interpreter. Both come from pkgs-php, the newer nixpkgs branch
    # defined above, because the system's own branch stops at 8.5. On a
    # nixpkgs bump, check whether a newer phpNN exists and move both lines
    # together.
    pkgs-php.php86                   # PHP 8.6 interpreter (CLI)
    pkgs-php.php86Packages.composer  # PHP dependency manager
    subversion               # Subversion version control (svn)
    (jekyll.override {       # Static site generator; full variant bundles
      withOptionalDependencies = true;  # jekyll-feed etc. needed by the blog
    })
    imagemagick              # `convert` — used by the blog's og_image plugin
    exiftool                 # Embeds bibliographic metadata in the blog's PDF editions
    commonmeta               # Scholarly-metadata format converter (built above)
    sequoia-cli              # Publish blog posts to the AT Protocol (built above)
    commitizen               # Conventional-commit helper
    github-cli               # GitHub CLI (`gh`)
    awscli2                  # AWS CLI v2 (`aws`); self-contained, credentials via `aws configure`
    postman                  # API client (unfree; nixpkgs repackages the upstream Linux build, ARM included)
    # Claude Code comes from the claude-code-nix flake input (see flake.nix),
    # not nixpkgs, so `claude` tracks upstream releases instead of nixpkgs'
    # review queue.
    inputs.claude-code.packages.${pkgs.stdenv.hostPlatform.system}.default
    codex                    # OpenAI Codex CLI coding agent
    pkg-config               # Package checker
    libmysqlclient           # MySQL client
    mariadb                  # MariaDB
    mariadb-connector-c      # MariaDB C files
    mariadb-connector-c.dev  # MariaDB C headers
    postgresql               # Postgres
    # pg_config is NOT in the postgresql package above: nixpkgs splits it into
    # its own package so the server closure doesn't drag in the -dev output.
    # Without it, `uv sync` on a project that builds psycopg[c] (or any C
    # libpq binding) fails with "No such file or directory: 'pg_config'".
    # This wrapper also references postgresql.dev, so the libpq headers and
    # library that its --includedir/--libdir report are in the closure too.
    postgresql.pg_config     # `pg_config` for building psycopg[c] etc.
    sqlitebrowser            # DB Browser for SQLite: GUI table/data view, default .sqlite opener (home/martin/sqlite-browser.nix)
    stdenv.cc                # Native C/C++ compiler and linker
    gnumake                  # Build toolchain
    binutils
    cmake
    ninja
    meson
    autoconf
    automake
    libtool
    m4
    patch
    tcpdump
    # docker CLI is provided by virtualisation.docker (see virtualisation.nix)

    # --- Web browsers & automation ---
    # Chromium stands in for Google Chrome, which cannot be installed here.
    # Chrome is a Google-built binary that nixpkgs only repackages, and Google
    # publishes no ARM Linux build, so meta.platforms is:
    #
    #   x86_64-linux, x86_64-darwin, aarch64-darwin
    #
    # The original host is aarch64-linux (ARM VM on Apple Silicon), so evaluation fails
    # with "not available on the requested hostPlatform". allowUnsupportedSystem
    # does NOT rescue it: that flag only suppresses the platform check, and the
    # build then fails anyway because there is no ARM binary to fetch. Emulating
    # x86_64 via binfmt would work in principle but is a poor trade for a
    # browser, which wants native graphics and CPU.
    #
    # Chromium is therefore the backup browser on every host, the x86_64
    # ones included, so all machines carry the same package and the same dock
    # favourite. Firefox is the principal browser and the default (see
    # home/martin/browser.nix). Should Chrome itself ever be wanted on an
    # x86_64 host, it is the line below (allowUnfree is already set in
    # modules/nixos/nix.nix); its desktop ID is google-chrome.desktop, so the
    # dock favourites in home/martin/gnome.nix would need to follow.
    #
    #   google-chrome        # Web browser (unfree; desktop ID google-chrome.desktop)
    #
    # If the draw is Google-account sync or Widevine DRM rather than Chrome
    # itself, brave or vivaldi are Chromium-based, build on aarch64-linux, and
    # keep working sync — Google restricts the sync API to official builds.
    chromium                 # Backup web browser (desktop ID chromium-browser.desktop)
    puppeteer-cli            # Headless-Chrome automation CLI (bundles its own Chromium)
    chromedriver             # Add chromedriver for selenium
    tor-browser'             # Tor Browser (official nightly aarch64 build on ARM, see above)
    lagrange                 # Gemini/Gopher/Finger browser (gmi.skyjake.fi/lagrange)

    # --- Networking & VPN ---
    tailscale                # Mesh VPN
    tailscale-systray        # Tailscale system-tray indicator
    openvpn3                 # OpenVPN 3 client
    dig                      # DNS lookup tool (BIND's dig, plus nslookup/host)

    # --- Security & authentication ---
    _1password-gui           # 1Password desktop app
    _1password-cli           # 1Password CLI (`op`)
    bitwarden-desktop        # Bitwarden desktop app
    bitwarden-cli            # Bitwarden CLI (`bw`)
    yubikey-manager          # YubiKey configuration tool (ykman)
    yubikey-personalization  # YubiKey personalization utilities
    yubioath-flutter         # Yubico Authenticator: TOTP codes stored on the key
    age                      # Modern file encryption
    age-plugin-yubikey       # age identities held in the YubiKey's PIV slots
    # NOTE: the OpenPGP stack itself needs no entries here: programs.gnupg.agent
    # (security.nix) installs gnupg and runs gpg-agent, GNOME supplies
    # pinentry-gnome3, and pcscd (security.nix) covers smartcard/YubiKey
    # OpenPGP. gpa was tried as a GUI front-end and removed: it crashes at
    # startup on this system.
    gpgfrontend              # Graphical front-end to GnuPG (AppImage wrap, built above)
    # GpgFrontend looks along PATH for a graphical pinentry by name and warns
    # at every start when it finds none. gpg-agent is given its pinentry by
    # store path (/etc/gnupg/gpg-agent.conf), which puts nothing on PATH, so
    # the same package is installed here to be found. Nothing changes for the
    # agent itself.
    config.programs.gnupg.agent.pinentryPackage  # pinentry-gnome3 under GNOME

    # --- Office & research ---
    libreoffice-fresh        # Office suite (UI language packs en-GB and en-US are compiled in)
    # LibreOffice's nixpkgs wrapper adds every profile's share/hunspell and
    # share/hyphen to DICPATH, so spelling and hyphenation dictionaries are
    # installed as ordinary system packages. en_GB-ise is the standard -ise
    # British wordlist; en_GB-large would accept both -ise and -ize.
    hunspellDicts.en_GB-ise  # British English spelling (LibreOffice, Firefox)
    hunspellDicts.en_US      # American English spelling
    hyphenDicts.en_GB        # British English hyphenation
    hyphenDicts.en_US        # American English hyphenation
    zotero                   # Reference / citation manager
    pdftk                    # PDF manipulation toolkit

    # --- Graphics & media ---
    audacity                 # Audio editor
    gimp-with-plugins        # Image editor with plugins
    rhythmbox                # GNOME music player
    vlc                      # Media player
    ymuse                    # GTK client for the Music Player Daemon (MPD)
    yt-dlp                   # CLI media downloader

    # --- Communication ---
    # Thunderbird is in email.nix.
    signal-desktop           # Signal messenger
    telegram-desktop         # Telegram messenger
    holos                    # holos.social desktop client (AppImage wrap, built above)

    # --- System & disk utilities ---
    libnotify                # Desktop notifications from the CLI (notify-send)
    xclip                    # X11 clipboard CLI (X apps/XWayland; Wayland side is
                             # wl-clipboard, from transcribe.nix)
    file-roller              # Zip file handler
    gparted                  # Partition editor
    safeeyes                 # Break reminder to reduce eye strain
    remmina                  # RDP client

    # --- Miscellaneous (tools installed from third-party flakes/systems) ---
    inputs.herdr.packages.${pkgs.stdenv.hostPlatform.system}.default                # Terminal multiplexer for AI agents
    inputs.worksummary.packages.${pkgs.stdenv.hostPlatform.system}.default          # Self-authored work-logging CLI; bundles its own fish completion.
  ];

  # nix-ld provides a stub dynamic loader at the conventional /lib64/ld-linux
  # path (which does not otherwise exist on NixOS), so prebuilt, non-Nix ELF
  # binaries can find an interpreter and their libraries. uv needs this: it
  # downloads standalone CPython builds from python-build-standalone that are
  # dynamically linked against a normal FHS layout, and without nix-ld they fail
  # to execute with "no such file or directory" on the missing loader.
  programs.nix-ld.enable = true;

  # We have to set the environment variable for pkg-config to be able to find
  # the C header files for MariaDB. This let us buils mysqlclient in python.
  environment.sessionVariables.PKG_CONFIG_PATH =
    lib.makeSearchPath "lib/pkgconfig" [
      pkgs.mariadb-connector-c.dev
    ];

  # The Zotero↔LibreOffice integration is registered per-user via Home Manager
  # (home/martin/zotero.nix), not a system.userActivationScripts fragment: the
  # latter runs user activation for every session including gdm-greeter, which
  # hung switch-to-configuration on a D-Bus timeout.
}
