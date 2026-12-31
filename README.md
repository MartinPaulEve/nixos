# NixOS configuration

Flake-based NixOS configuration for several machines that share one set of
modules and one home directory configuration. Each directory under `hosts/` is
a machine, named after its hostname: `nixos`, an aarch64 Parallels guest on a
Mac, and `nixos-amd64`, a bare-metal x86_64 machine with an AMD processor and
an NVIDIA card. This repository is the source of truth — rebuild directly from
here. [`AMD64.md`](AMD64.md) covers the bare-metal side: what differs, how to
install it, how to add or rename a machine, and what state has to be carried
across by hand.

## Layout

```
flake.nix                  Flake inputs (nixpkgs, nixpkgs-php, home-manager, herdr, worksummary, claude-code); one output per hosts/ directory
hosts/                     One directory per machine; the directory name is the hostname
  nixos/                   The aarch64 Parallels guest
    default.nix            Hardware scan + virtio early KMS
    hardware-configuration.nix
  animal/                  Bare metal: AMD CPU + RTX 50-series card, dual boot via GRUB (see AMD64.md)
    default.nix            Hardware profiles, the USB hub quirk, PCIe power saving off, no waldorf mount
    central-home.nix       The older home partition at ~/mounts/central_home; ~/Documents, ~/Music, ~/Pictures, ~/Dropbox linked onto it
    dropbox.nix            The Dropbox client, as a user service, synchronising the copy of the folder on that partition
    storage.nix            The 16TB hard drive (NTFS, shared with Windows) at /srv/storage, linked as ~/mounts/storage
    jellyfin.nix           Jellyfin media server for the home network and the tailnet, serving /srv/storage/Library
    ollama.nix             Ollama, serving the Qwen 3.8 language model from the graphics card to the tailnet
    ssh.nix                SSH logins with post-quantum keys only: the laptop's key, the key exchange and the host key
    compose-stacks.nix     Docker Compose stacks as units that start at boot, from images built with the system
    traefik.nix            Traefik in a container: serves this machine's APIs to the tailnet, finding them by their labels
    traefik/compose.yml    Its compose file
    nas-api.nix            The NAS boxes' API in a container behind Traefik, its SSH key and the helper that mounts for it
    id_mldsa44_ed25519.pub animal's own SSH public key, which may sign requests to that API
    hardware-configuration.nix
    monitors.xml           Three-monitor layout for the login screen (installed as /etc/xdg/monitors.xml)
  nixos-amd64/             Bare metal: AMD CPU + NVIDIA card (see AMD64.md); copy it to add a machine
    default.nix            Picks the hardware profiles this machine needs
    hardware-configuration.nix  Placeholder until regenerated on the machine at install time
modules/
  hardware/                Opt-in machine profiles, imported by the hosts that need them
    amd.nix                AMD CPU: microcode, firmware, KVM, fwupd
    grub.nix               GRUB instead of systemd-boot, listing other operating systems (dual-boot machines)
    intel.nix              Intel CPU: the same
    mt7927-bluetooth.nix   MediaTek MT7927 onboard Bluetooth: the firmware file linux-firmware lacks
    nvidia.nix             NVIDIA card on NVIDIA's driver: modesetting, suspend, early KMS
    usb-hub-recover.nix    Re-enumerates a USB hub that dropped off the bus during boot
  nixos/                   System-level modules, aggregated by default.nix
    audio.nix              PipeWire
    boot.nix               Bootloader (systemd-boot unless the host imports grub.nix), kernel, Plymouth splash
    cifs-shares/           CIFS shares as fstab entries, never mounted automatically; addresses + mountpoints come from a private file on the machine
    desktop.nix            X11, GNOME, GNOME Tweaks, Firefox, ghostty as the xdg default terminal
    email.nix              Thunderbird
    espanso.nix            espanso text expander: Wayland build, user service, uinput access
    fonts.nix              System fonts, incl. Nerd Fonts
    immurok/               immurok fingerprint key: companion app built from source, its daemon, a fingerprint for sudo and polkit
    keyd.nix               System-wide key remapping (evdev, Wayland-safe)
    localization.nix       Time zone, locale, console keymap
    mounts.nix             Boot-time creation of ~/mounts sshfs mountpoints (tmpfiles); per-host sshfsMounts.exclude
    networking.nix         NetworkManager, firewall, Tailscale, OpenVPN, NextDNS (DoT)
    nix.nix                Nix daemon settings, unfree
    packages.nix           System packages + Zotero/LibreOffice integration
    plymouth-themes/       Vendored Plymouth boot theme (nixos-mac-style)
    power.nix              Battery/power tuning for the Parallels guest
    printing.nix           CUPS + Avahi
    security.nix           SSH, 1Password, YubiKey, GnuPG
    shutdown.nix           Shutdown latency fixes (caps user-service stop timeouts)
    transcribe.nix         Runtime deps for mpe-transcribe voice transcription (ydotool, clipboard, groups)
    users.nix              User accounts, login shell, SSH authorized keys (a host can have its own list)
    virtualisation.nix     Docker
    vm.nix                 QEMU/SPICE test-VM variant (build-vm only; never affects the real system)
    wispr-flow/            Wispr Flow voice dictation (x86_64 only): upstream's AppImage, its version + hash in pin.json
home/                      Home Manager wiring, attached as a NixOS module
  default.nix              Enables home-manager and attaches per-user config
  martin/                  Per-user configuration
    default.nix
    avatar.nix             Profile picture (~/.face); image in avatar.jpg
    bitwarden.nix          Bitwarden notes only: the app manages its own autostart (a declarative entry breaks it)
    browser.nix            Firefox as the default browser (via xdg-mime); Chromium is the backup
    byobu.nix              Byobu backend configuration
    espanso.nix            espanso options and snippets, verbatim from espanso/
    fish.nix               Fish shell: context-aware byobu launch (NOBYOBU escape hatch), fastfetch, autoloaded functions
    ghostty.nix            Ghostty terminal: large scrollback, plus a "no byobu" desktop entry under its own app class
    git.nix                Git config, incl. SSH commit signing via the Bitwarden SSH agent
    gnome.nix              GNOME settings as declarative dconf
    mac-folders.nix        Maps the macOS host's Parallels-shared folders into $HOME
    markdown-preview.nix   inlyne config + sets it as the default Markdown opener (via xdg-mime, not xdg.mimeApps)
    mounts.nix             sshfs mounts under ~/mounts (systemd user services) + sshmount/sshumount helpers
    music.nix              Music tagging: beets (declarative config) + EasyTAG
    nas.nix                The NAS boxes: the devices file in ~/mounts and the program behind naswake, nasoff and nasstatus, which ask the API on animal
    obsidian.nix           Pinned Obsidian community plugins for the commons-docs vault
    remmina.nix            Pins Remmina's self-created autostart entry to Hidden=true
    shell.nix              Starship prompt + Atuin history
    sqlite-browser.nix     Makes DB Browser for SQLite the default opener for SQLite files (via xdg-mime)
    ssh.nix                OpenSSH client config + public keys (verbatim from ssh/)
    sublime.nix            Sublime Text plugins (Jekyll, MarkdownEditing), pinned, + the inlyne preview command
    sublime-default.nix    Sublime Text as the default text-file opener (via xdg-mime, like markdown-preview.nix)
    transcribe.nix         mpe-transcribe voice transcription: standalone on an NVIDIA machine, client of the Mac on the Parallels guest
    unison.nix             Unison sync profile (the folders synchronised can be set per host)
    whipper.nix            Whipper CD ripper package + config
    wispr-flow.nix         Wispr Flow's login entry, menu entry and GNOME Shell extension, declared so the app does not write its own
    zotero.nix             Registers the Zotero LibreOffice extension (per-user)
    functions/             Fish functions, linked into ~/.config/fish/functions
    nas/                   The NAS boxes program (Python, run with uv): the commands, the API they ask and its compose file, the tests and nas_devices.json
    gnome/                 GNOME assets (monitors.xml display layout)
    ssh/                   ~/.ssh/config source and public keys (secrets stay in the Bitwarden agent)
    sublime/               Sublime User files (Jekyll front-matter override, markdown preview plugins)
    espanso/               espanso config source (config/default.yml, match/*.yml)
    whipper/               Whipper config source
tests/
  animal_bluetooth.nix     Checks animal's kernel and firmware can start its onboard Bluetooth adapter (builds; run by hand)
  animal_dropbox_vm.nix    Boots a VM to check the Dropbox client starts only with ~/Dropbox linked onto the mounted volume (run by hand)
  animal_nas_api_vm.nix    Boots VMs to check the NAS boxes' API and Traefik: who can reach them, who may act, and that a box is woken, mounted and shut down (run by hand)
  animal_jellyfin_vm.nix   Boots VMs to check Jellyfin answers the home network and nobody outside it (run by hand)
  animal_ollama_vm.nix     Boots VMs to check Ollama answers the tailnet and no other network (run by hand)
  animal_ssh_vm.nix        Boots VMs to check which SSH keys get in to animal (run by hand)
  build_test.sh            Tests for what the rebuild scripts launch
  cifs_shares.nix          Checks for the CIFS shares, against stand-in private files in fixtures/ (part of hosts.nix)
  cifs_shares_vm.nix       Boots VMs to check an ordinary user can mount, use and unmount a share (run by hand)
  hosts.nix                Evaluation-only checks that all hosts stay in step (run via check_hosts.sh)
  immurok_vm.nix           Boots a VM to check sudo still falls through to the password without the immurok key (run by hand)
  install_test.sh          Tests for scripts/install.sh against fake machines
  nas_api.nix              Checks animal alone runs the NAS boxes' API and Traefik, for the tailnet only, and who may sign (part of hosts.nix)
  nas_boxes.nix            Checks every host has the NAS devices file, program and commands (part of hosts.nix)
  nas_test.sh              Tests for the NAS boxes program (commands, API, mount helper) against a made-up network, and for the fish functions that run it
  qwen_functions_test.sh   Tests for the qwenload and qwenunload fish functions against a stand-in Ollama
  update_test.sh           Tests for what scripts/update.sh updates, and when it rebuilds
  update_wispr_flow_test.sh  Tests for scripts/update_wispr_flow.sh against made-up signed feeds
  wispr_flow.nix           Checks for Wispr Flow: all of it on x86_64, none of it elsewhere (part of hosts.nix)
scripts/                   Environment-management commands (on PATH; see scripts/README.md)
  install.sh               Set a machine up from a base NixOS install: asks for hostname + hardware, writes hosts/<name>
  build_aarch64_mac.sh     Rebuild + switch the Mac/Parallels guest
  build_amd64_metal.sh     Rebuild + switch a bare-metal machine (output chosen by hostname)
  update.sh                Update nixpkgs, nixpkgs-php + home-manager and Wispr Flow, rebuild this machine, show what changed
  update_wispr_flow.sh     Pin upstream's latest Wispr Flow build (run by update.sh)
  check_hosts.sh           Check the two hosts still evaluate to the same packages and home
  build_x86_vm_spice.sh    Build the x86_64 SPICE test VM
  vm_start.sh              Start the test VM (headless, SPICE on localhost:5930)
  vm_shutdown.sh           Gracefully shut the test VM down
  spice_vm_connect.sh      Open remote-viewer on the running test VM
```

## Keeping up to date

Security fixes reach a NixOS system one way only: the `nixpkgs` input moves to
a newer commit of the stable branch (`nixos-26.05`, where upstream backports
patches) and the system is rebuilt. Nothing updates in the background. Run
`update.sh` about once a week and after any serious CVE; it updates `nixpkgs`,
`nixpkgs-php` (the newer branch PHP alone is taken from, see below) and
`home-manager`, commits the lock, rebuilds, and prints the closure diff
and whether a reboot is needed for a new kernel. `update.sh --all` also pulls
the latest `claude-code`, `herdr` and `worksummary`.

The same run keeps Wispr Flow current. It is not a flake input: it is
upstream's AppImage at a version and hash pinned in
`modules/nixos/wispr-flow/pin.json`, and from `/nix/store` it cannot update
itself. `update.sh` therefore runs `update_wispr_flow.sh`, which reads the
update feed the app's own updater reads, checks its signature against
upstream's release keys, and commits the new version and hash; a moved pin
triggers the rebuild just as a moved lock does (on the x86_64 machines, the
only ones with the app). `update.sh wispr-flow` does only that. If the feed
cannot be fetched or its signature is refused, the script says so and carries
on with everything else.

Each stable release is supported for about a month after the next one ships
(releases land in May and November). Moving to a new release means changing
the `nixpkgs` and `home-manager` branch names in `flake.nix`, then
`update.sh --rebuild`; try it in the x86 test VM first. From 26.11 on, the
`nixpkgs-php` input can go at the same time: `flake.nix` says how.

Housekeeping is automatic (`modules/nixos/nix.nix`): a weekly timer deletes
generations older than 14 days and collects garbage, another hard-links
duplicate store files, and the boot menu lists the last 10 generations.

Outside the flake: `~/.local/share/mpe-transcribe` is a plain clone
(`git pull`); `sequoia-cli` and `gpgfrontend` are hash-pinned in `packages.nix` and
need manual version bumps (Wispr Flow is hash-pinned too, but `update.sh`
moves its pin); Firefox extensions and `uv`-managed Pythons update
themselves.

## Packages

System-wide packages live in `modules/nixos/packages.nix`, grouped by
function:

| Category | Packages |
| --- | --- |
| Userspace filesystem mounts | sshfs, fuse |
| Core CLI utilities | wget, curl, nano, jq, net-tools, expect, libargon2 |
| Terminal / shell | eza, btop, zellij, fastfetch, byobu, tmux |
| File sync & dotfiles | rsync, unison, stow |
| Editors & IDEs | JetBrains PyCharm / PhpStorm / WebStorm, Sublime Text, Obsidian, inlyne |
| Development tooling | jdk, uv, bundler, php (8.6, pinned via `php86`), composer, subversion, jekyll, imagemagick, exiftool, commonmeta, sequoia-cli, commitizen, github-cli, awscli2, claude-code (flake, always-latest), codex |
| Build toolchain & C libraries | gcc, gnumake, binutils, cmake, ninja, meson, autoconf, automake, libtool, m4, patch, pkg-config, libmysqlclient, mariadb (+ connector headers), postgresql |
| Web browsers & automation | chromium, tor-browser, puppeteer-cli, chromedriver |
| Networking & VPN | tailscale, tailscale-systray, openvpn3, tcpdump |
| Security & authentication | 1Password (GUI + CLI), Bitwarden (GUI + CLI), GpgFrontend, YubiKey tooling (yubikey-manager, pam_u2f, libfido2, Yubico Authenticator, age + age-plugin-yubikey; see docs/yubikey.md and docs/yubikey-usage.md) |
| Office & research | libreoffice-fresh, zotero, pdftk |
| Graphics & media | audacity, gimp-with-plugins, rhythmbox, vlc, ymuse, yt-dlp |
| Communication | signal-desktop, telegram-desktop |
| System & disk utilities | libnotify, xclip, file-roller, gparted, safeeyes, remmina |
| Miscellaneous | herdr, worksummary |

Not everything installed lives in that list. Several modules pull in their own
packages, or enable a NixOS/Home Manager `programs.*`/`services.*` option that
installs one as a side effect:

| Where | What it installs |
| --- | --- |
| `modules/nixos/desktop.nix` | GNOME (via `services.desktopManager.gnome`), GNOME Tweaks, Firefox (`programs.firefox`) |
| `modules/nixos/email.nix` | Thunderbird |
| `modules/nixos/security.nix` | GnuPG + `gpg-agent` (`programs.gnupg.agent`), `pam_u2f` / `pamu2fcfg` (YubiKey enrolment), the 1Password polkit integration |
| `modules/nixos/networking.nix` | NetworkManager, `tailscaled`, OpenVPN 3 (`programs.openvpn3`) |
| `modules/nixos/virtualisation.nix` | Docker daemon + CLI |
| `modules/nixos/transcribe.nix` | `wl-clipboard` (`wl-copy`/`wl-paste`), `ydotool` + `ydotoold` |
| `modules/nixos/keyd.nix` | keyd (system-wide key remapping daemon) |
| `modules/nixos/immurok/` | The immurok fingerprint key's companion app, built from source: `immurok-daemon`, `immurok-cli`, `imk`, the "immurok" settings app, `pam_immurok.so` |
| `modules/nixos/wispr-flow/` | Wispr Flow voice dictation, from upstream's AppImage (x86_64 machines only) |
| `modules/nixos/users.nix` | `users.martin.packages`: Thunderbird (duplicate of `email.nix`'s, harmless), Python 3, the dash-to-dock, appindicator and clipboard-indicator GNOME Shell extensions |
| `modules/nixos/fonts.nix` | Nerd Fonts (CaskaydiaCove, Symbols Only) |
| `home/martin/shell.nix` | Starship prompt, Atuin shell history |
| `home/martin/music.nix` | beets (declarative config), EasyTAG |
| `home/martin/whipper.nix` | whipper CD ripper |
| `home/martin/sublime.nix`, `obsidian.nix` | Pinned Sublime Text and Obsidian plugins (not apps; see below) |

espanso (text expander) is declared in `modules/nixos/espanso.nix`; its
snippets and options come from `home/martin/espanso.nix`, see the espanso
note below.

The immurok wireless fingerprint key is declared in `modules/nixos/immurok/`.
Its Linux companion app is not in nixpkgs, and upstream's own install
(packages, or `make install`) writes into `/usr/local`, `/etc/pam.d` and
`/etc/systemd`, so `package.nix` builds the pinned release from source
(a Rust workspace plus a C PAM module, with upstream's tests run in the
build) and `default.nix` declares the rest: the daemon under an account of
its own, the agent that shows its dialogs in the login session, and a
fingerprint as an optional first factor for sudo and polkit, ahead of the
YubiKey tap and the password. Without the key to hand nothing changes: the
prompt falls straight through to the next factor.

Pairing is per machine and stays out of the repository (in
`/var/lib/immurok`): open "immurok" from the app menu, or run
`immurok-cli pair`, then enrol a fingerprint; `sudo -k && sudo true` should
then ask for a touch. Two things in the app do not apply here. Its PAM page
can only report, since the PAM lines come from this configuration. And its
SSH switch rewrites `~/.ssh/config`, which Home Manager owns
(`home/martin/ssh.nix`); leave it off, or put the `IdentityAgent` line in
`home/martin/ssh/config`. On a version bump, set the version in
`package.nix`, reset both hashes to `lib.fakeHash`, rebuild, copy the
reported hashes back, and run `tests/immurok_vm.nix` (its header says how),
which boots a VM to check that sudo still falls through to the password.

The key is a Bluetooth device, and on `animal` the Bluetooth adapter is the
one on the motherboard, a MediaTek MT7927. That adapter needs a kernel from
7.1 onwards, which is one reason every host runs the newest kernel
(`boot.nix`), and a firmware file that `linux-firmware` does not carry, which
`modules/hardware/mt7927-bluetooth.nix` fetches, pinned by hash; that file
says where it comes from and when it can be deleted. After a kernel or
firmware update, `tests/animal_bluetooth.nix` (its header says how) checks
that the two still fit each other.

PHP and Composer are the one thing not built from the system's own nixpkgs
branch. PHP 8.6 came out after `nixos-26.05` was cut and is not backported to
it, so `php86` and its Composer come from `nixos-26.11` through a second
input, `nixpkgs-php`; nothing else uses it. `tests/update_test.sh` checks
that the weekly update still covers it.

Sublime Text is pulled from a dedicated `pkgs` instance that permits the
insecure OpenSSL 1.1 it depends on, scoped so the exception never applies to
the rest of the system. (Bitwarden's desktop app lived there too while it
shipped an end-of-life Electron; nixpkgs now builds it against a supported
one, so it comes from the regular package set.) The Docker CLI is
provided separately by `virtualisation.nix`. After activation, the Zotero
LibreOffice integration extension is registered automatically.

Rhythmbox's plugin set is pinned declaratively (dconf, in
`home/martin/gnome.nix`) rather than left to the app: Rhythmbox normally
enables its default plugins only on "first sight" of each one, which is
fragile once per-user state exists. The pinned set is the stock defaults plus
the point of the exercise, `audioscrobbler` — the Last.fm/Libre.fm scrobbling
plugin — so Last.fm support is always available under Preferences → Plugins.
The Last.fm account login itself is interactive (the plugin's preferences
pane) and its session key is per-user state outside this repo.

The OpenPGP stack itself is not in the list because it is assembled
elsewhere: `programs.gnupg.agent` in `modules/nixos/security.nix` installs
GnuPG itself and runs `gpg-agent`, which doubles as the SSH agent; GNOME's
desktop module supplies `pinentry-gnome3` for passphrase prompts; and `pcscd`
(also `security.nix`) provides the smartcard access used for OpenPGP keys on a
YubiKey.

The graphical front-end to all of that is
[GpgFrontend](https://gpgfrontend.bktus.com) ("Gpg Frontend" in the app
menu). It is not in nixpkgs, so `packages.nix` wraps upstream's AppImage, one
per architecture, each pinned by hash after its OpenPGP signature was checked
against the maintainer's key; the comment there has the commands to repeat on
a version bump. The image carries its own Qt but no GnuPG: it works on the
system's `gpg`, agent and `~/.gnupg`, so it shows the same keys, and the same
YubiKey, as the terminal does. Two things follow from how it is built.
It looks along `PATH` for a graphical pinentry and warns at every start when
it finds none, so the agent's pinentry package is installed system-wide as
well, purely to be found. And the image leaves out Qt's Wayland shell
plugins, so under GNOME it runs through XWayland; Qt falls back to that by
itself, with a few `qt.qpa.wayland` lines on stderr when started from a
terminal. (`gpa` was tried as a front-end first and removed again: it
crashes at startup on this system.)

[Wispr Flow](https://wisprflow.ai) is voice dictation: hold a key, speak, and
the text lands in the focused window, transcribed on Wispr's servers. It is
declared in `modules/nixos/wispr-flow/`, which wraps upstream's AppImage the
same way. Upstream builds it for x86_64 only, so the bare-metal machines have
it and the aarch64 Parallels guest does not. It is in the app menu and starts
at login, in the tray. The app expects to manage itself, and three of the
files it would write go wrong on NixOS, so `home/martin/wispr-flow.nix`
declares them instead: its login entry (the app's own points at the unwrapped
binary in `/nix/store`), a menu entry in the home directory (the app's own is
a hidden placeholder that would take it out of the menu), and the GNOME Shell
extension it pastes through (the app's own is a read-only copy it could never
replace). That file's comments have the detail, including what the app logs
when it finds its login entry is not its own to rewrite. Two consequences:
"Launch at login" in the app's settings only holds until the next rebuild, so
turn it off in `wispr-flow.nix` instead; and new builds arrive through
`update.sh` (above), not the app's updater, which stays idle.

One-time setup per machine, after the first rebuild with it: open "Wispr
Flow", sign in, pick the microphone and the shortcut, then log out and in
again so the desktop loads the extension. The dictation shortcut is a GNOME
custom shortcut the app registers for itself (Settings → Keyboard); account,
settings and history live in `~/.config/Wispr Flow`. It runs beside
mpe-transcribe (below) without either knowing of the other, so give the two
different shortcuts.

Sublime Text plugins are pinned declaratively in `home/martin/sublime.nix`
rather than installed at runtime through Package Control: each plugin's release
tarball is fetched by hash and unpacked into `Packages/`, where Sublime loads it
automatically. This installs the Jekyll plugin (pointed at the blog's
`_posts`/`_drafts`/`_templates`) and MarkdownEditing (enhanced markdown editing
with automatic folding of inline link URLs). Because the settings files are
store symlinks, adjust plugin options in the Nix module and rebuild — not
through Sublime's own settings UI.

The Jekyll plugin's new-post/new-draft front matter is customised by
`home/martin/sublime/jekyll_eve_frontmatter.py`, installed into
`Packages/User/` (which Sublime loads last, so its re-registered commands
replace the stock ones without touching the plugin itself). New posts get a
quoted title, today's date, a DOI minted at creation time via `commonmeta
encode`, and the eve.gd image placeholder block. The README installed
alongside it documents the details.

Markdown is previewed with inlyne, a native (Rust, GPU-rendered) viewer that
watches the file it is showing and re-renders on every save, so it sits beside
Sublime as a live preview. "Markdown: Open Preview" in Sublime's command
palette (alt+p in markdown files; `home/martin/sublime/markdown_preview.py`)
launches it on the current file, and `home/martin/markdown-preview.nix` makes
it the default opener for `.md` files and sets its theme to follow GNOME's
light/dark preference. Because `Packages/User/Default (Linux).sublime-keymap`
is now a store symlink, further user keybindings belong in `sublime.nix`. Moji
(Electron) was tried first and crashed at startup; Apostrophe, the GNOME-native
alternative, only offers a reload prompt when the file changes on disk, which
makes it an editor rather than a preview for edits made elsewhere.

`commonmeta` (a scholarly-metadata format converter) is not packaged in
nixpkgs, so `packages.nix` builds it from its pinned upstream release with
`buildGoModule`. Its upstream test suite is disabled in the build because it
reaches the network and diffs against live services; on a version bump, reset
`vendorHash` to `lib.fakeHash`, rebuild, and copy the reported hash back.

`sequoia-cli` (publishes blog posts to the AT Protocol) is likewise absent from
nixpkgs. It is distributed only on npm, but the published tarball is a single
self-contained `bun build` bundle, so `packages.nix` just fetches it by hash and
wraps it with node — no npm install step. On a version bump, update the version
and hash (`nix store prefetch-file <tarball-url>`).

`programs.nix-ld.enable` is set in `packages.nix` so prebuilt, non-Nix ELF
binaries can find a dynamic loader at the FHS `/lib64/ld-linux` path NixOS
otherwise lacks. `uv` relies on this: the standalone CPython builds it downloads
are dynamically linked for a normal FHS layout and will not run without it.

The browser is Chromium rather than Google Chrome: Google ships no
`aarch64-linux` build of Chrome, and this host is ARM, so `google-chrome`
refuses to evaluate. `allowUnsupportedSystem` does not help — there is no ARM
binary to unpack. `packages.nix` carries a commented-out `google-chrome` line
and the full rationale, for use if this config is ever run on x86_64.

Tor Browser has a similar ARM problem: upstream ships stable binaries only for
x86_64/i686 Linux. Rather than emulating the x86_64 build (tried; unusably
slow), `packages.nix` overrides the nixpkgs derivation on aarch64 to swap in
the Tor Project's official *nightly* aarch64 tarball, keeping the rest of the
packaging intact; x86_64 hosts get plain `pkgs.tor-browser`. Nightly date
directories eventually rotate off the server, so the pinned URL goes stale —
the comment in `packages.nix` explains how to bump it (and warns that the
local network filter blocks `*.torproject.org`, so downloading needs an
unfiltered route).

The GNOME dock favourites in `home/martin/gnome.nix` are matched by exact
desktop-entry ID, and GNOME silently drops any entry it cannot resolve — a
wrong ID looks like the app simply refusing to pin. IDs must match the
`.desktop` filename the package actually ships, which is not always the
package name: Chromium installs `chromium-browser.desktop`, not
`chromium.desktop`, and Telegram installs `org.telegram.desktop`. Check with
`ls /run/current-system/sw/share/applications` before adding a favourite.

The clipboard manager is the [Clipboard
Indicator](https://github.com/Tudmotu/gnome-shell-extension-clipboard-indicator)
GNOME Shell extension (`gnomeExtensions.clipboard-indicator` in
`modules/nixos/users.nix`, enabled in `home/martin/gnome.nix`). It is pure
GJS — no daemon, no D-Bus service — and tracks GNOME releases closely, so it
needs nothing beyond the extension package. Ctrl+F9 opens the history menu,
Ctrl+F11/Ctrl+F12 cycle through entries, Ctrl+F8 toggles private mode, and
Ctrl+F10 clears the history; all are changeable in the extension's settings
(also exposed in GNOME's Extensions app), or pinnable in dconf under
`org/gnome/shell/extensions/clipboard-indicator`. History persists in
`~/.cache/clipboard-indicator@tudmotu.com/` in plain text, so copy
passwords with private mode on, or set `cache-only-favorites`.

GPaste was tried first (`programs.gpaste`) and removed: nixpkgs carries 45.5,
the last GTK 3 release, two GNOME versions behind the running shell. On GNOME
50 it cannot grab its shortcuts (`GrabAccelerators is not allowed`, falling
back to an X11 keybinder that does nothing under Wayland), and its window
closed/crashed whenever a history entry was clicked. Its history file,
`~/.local/share/gpaste/history.xml`, is left behind and can be deleted.

The user profile picture is tracked as `home/martin/avatar.jpg`. `users.nix`
links it to `/var/lib/AccountsService/icons/martin` *and* writes the
AccountsService state file `/var/lib/AccountsService/users/martin` with a
matching `Icon=` entry. Both are required for the GDM login screen: GDM reads
avatars over D-Bus from AccountsService, which only reports an icon it has
recorded in that state file. The `~/.face` copy installed by
`home/martin/avatar.nix` is not sufficient on its own, because the greeter runs
as the `gdm` user and cannot read the `0700` home directory. Because both paths
are managed declaratively, changing the avatar in GNOME Settings will not
persist — replace `avatar.jpg` and rebuild.

Email is `modules/nixos/email.nix`, which installs Thunderbird.

The bootloader is systemd-boot (`modules/nixos/boot.nix`), except on a host
that imports `modules/hardware/grub.nix`: that one boots with GRUB, whose menu
also lists the other operating systems on the machine (found by `os-prober` on
every rebuild). `install.sh` picks whichever the machine already boots with.
The two must agree, because a rebuild adds new generations only to the menu of
the bootloader the configuration manages. **If a rebuild succeeds but a reboot
comes back in the old system** (old kernel, no graphics driver, `readlink
/run/booted-system` differing from `readlink /run/current-system` straight
after booting), the firmware is starting the other bootloader. `bootctl
status` lists the firmware's boot entries in order, and `grep -c BOOT_IMAGE
/proc/cmdline` prints 1 when GRUB started the running system. Either import
`grub.nix` in the host (or remove it) to match, or switch the firmware over
once with `sudo nixos-rebuild switch --install-bootloader --impure --flake
~/nixos#$(hostname)`, which installs the configured bootloader and puts it
first in the boot order.

Boot uses a graphical Plymouth splash (`modules/nixos/boot.nix`), with the
console quietened via `quiet`/`splash` kernel params so the splash shows in
place of kernel logs. The theme is `nixos-mac-style` — a macOS-style
boot animation carrying the NixOS logo — vendored under
`modules/nixos/plymouth-themes/` and packaged locally (its hardcoded `/usr/share`
image path is rewritten to the Nix store), since the upstream download is only a
short-lived signed URL.

For the splash to appear rather than flicker away mid-boot, the real KMS
driver must come up in the initrd *before* Plymouth starts drawing. Otherwise
Plymouth renders on the EFI simple-framebuffer (`simpledrm`) and the actual GPU
driver only loads seconds into stage-2 boot; that framebuffer handoff hides the
splash. The driver is therefore loaded early via `boot.initrd.kernelModules`.
**This value is machine-specific, so it is set per host**, not in `boot.nix`:
the Parallels guest (`hosts/nixos/default.nix`) and the QEMU test VM
(`modules/nixos/vm.nix`) use the paravirtualised `virtio_gpu`; hosts with an
NVIDIA card get NVIDIA's modules from `modules/hardware/nvidia.nix`. For other
hardware:

| Hardware | initrd module |
| --- | --- |
| Parallels / QEMU / KVM guest | `virtio_gpu` |
| Intel graphics | `i915` |
| AMD graphics | `amdgpu` |
| NVIDIA (NVIDIA's driver) | `nvidia`, `nvidia_modeset`, `nvidia_uvm`, `nvidia_drm` |
| NVIDIA (`nouveau`) | `nouveau` |
| Apple Silicon (bare metal) | `appledrm` / DCP stack |

Loading a driver with no matching device is harmless (it finds nothing and
no-ops) but provides no early-KMS benefit, so a host with a different GPU
should name its real driver in its own `hosts/<name>/default.nix`.

[keyd](https://github.com/rvaiya/keyd) (`modules/nixos/keyd.nix`) provides
system-wide key remapping at the evdev level, so it works under Wayland (unlike
the X11-only AutoKey). The chords are `Ctrl+Shift+3` for `£` and `Ctrl+4` for
`#`, and keyd remaps each onto the key combination the machine's layout
already has for that character rather than synthesising Unicode. On the
guest's `gb(mac)` layout the `3` key carries both (at Shift and AltGr), so
they emit `Shift+3` and `AltGr+3`. On the `us` layout of the bare-metal
machines `Ctrl+4` emits `Shift+3` (`#`), and there is no `£` to map the other
chord to.

The layout itself is chosen once, in `modules/nixos/desktop.nix`
(`services.xserver.xkb`): English (Macintosh) on the Parallels guest, English
(US) on real hardware. The GNOME input source in `home/martin/gnome.nix`, the
console keymap and the keyd chords are derived from it. A layout picked in
Settings → Keyboard does not last, because Home Manager writes the declared
one back at every login.

`modules/nixos/transcribe.nix` carries the system-side dependencies for
mpe-transcribe voice transcription: `wl-clipboard` (Wayland clipboard
get/set), `programs.ydotool.enable` (the `ydotoold` daemon that synthesises the
Ctrl+V paste), and membership of the `input` and `ydotool` groups so the evdev
hotkey listener can read `/dev/input/event*` and reach the ydotoold socket.
Group changes only apply to fresh sessions, so a re-login is needed after
first activation. For X11/XWayland apps the clipboard CLI is `xclip` (in
`packages.nix`); Wayland-native use goes through `wl-copy`/`wl-paste`.

The app itself is autostarted by `home/martin/transcribe.nix` as a systemd
user service tied to the graphical session, in one of two roles chosen by the
hardware:

| Machine | Unit | What it does |
| --- | --- | --- |
| NVIDIA card (the bare-metal hosts) | `transcribe` | Standalone: hotkey, recording from its own microphone, transcription on the GPU with NVIDIA's Parakeet model (`nvidia/parakeet-tdt-0.6b-v3`), paste. No network role at all. |
| aarch64 Parallels guest | `transcribe-client` | Client: hotkey and paste only; the Mac host records and transcribes, over encrypted UDP. |

Either way, on first start it clones the app into
`~/.local/share/mpe-transcribe` (from `~/Programming/mpe-transcribe` where
that checkout exists, otherwise from GitHub) — its own clone, because uv keeps
the virtualenv inside the project and each machine's config differs — and
`uv run` builds the venv from there (update later with
`git -C ~/.local/share/mpe-transcribe pull`, then restart the unit). The
config is generated in `home/martin/transcribe.nix`: hotkey, paste method and
corrections are shared by every machine, the model (standalone) or the Mac's
address (client) is added per role, and the result is linked into the clone
root as `transcribe.toml`, where the app looks for it. The client's
pre-shared key stays out of the repo in `~/.config/transcribe/psk`,
referenced from the toml by path.

The standalone install is PyTorch, NeMo and a CUDA runtime as prebuilt
wheels, which expect an ordinary Linux layout, so that unit runs uv inside a
small FHS environment (`buildFHSEnv`, in the same file) carrying Python 3.12,
PortAudio, libstdc++, a compiler for `python-evdev`, and the clipboard and
notification tools the app shells out to. The environment has an empty
`/dev/snd`, so the app reaches sound only through PipeWire: left to list the
hardware itself, it opened each card just as WirePlumber was probing them at
login, and the audio interface came up without its outputs (no ding, so the
hotkey seemed dead). Its first start is slow: several
gigabytes of wheels, then the model (cached in `~/.cache`); follow it with
`journalctl --user -fu transcribe`. The model stays loaded on the GPU (about
2 GB of VRAM) for as long as the unit runs.

`modules/nixos/espanso.nix` declares espanso: the Wayland build
(`espanso-wayland`), a systemd user service started with the graphical
session, and the device access its Wayland EVDEV backend needs. Reading
keyboards and injecting through `/dev/uinput` is granted three ways at once —
`services.espanso` installs the binary behind a `CAP_DAC_OVERRIDE` wrapper in
`/run/wrappers/bin` and runs the service from there, and martin is in the
`input` group (above) and the `uinput` group (`hardware.uinput`). Without the
uinput half espanso crash-loops, briefly flashing its layout-detection window
at every restart. The configuration is placed by Home Manager
(`home/martin/espanso.nix`): matches (the text-expansion snippets) from
`home/martin/espanso/match/*.yml` and global options from
`home/martin/espanso/config/default.yml`, each linked on its own into
`~/.config/espanso` so that `match/packages/`, where `espanso install` writes,
stays an ordinary folder. Edit them in the repo and rebuild; espanso reloads
on change. espanso 2.3.0 does not create a configuration itself — on a
machine with none it fails with "missing config directory" behind a
troubleshooting window that will not close — which Home Manager forestalls by
activating with the system switch, before any login. The unit only runs for members of
the `uinput` group, which keeps it out of the login screen's session, where
it would otherwise sit reading the keyboard as GDM's greeter user. A machine that still
has the old hand-written `~/.config/systemd/user/espanso.service` keeps using
it (a unit in the home directory outranks the system one) until that file is
deleted.

[worksummary](https://github.com/MartinPaulEve/worksummary) is a self-authored
CLI for logging daily work items. It is consumed as a flake input (built from a
`flake.nix` in its own repo) rather than vendored, so a rebuild always installs
whatever the `flake.lock` pins. Pull the latest release with:

```sh
nix flake update worksummary   # then rebuild
```

Its fish completion ships inside the package (under
`share/fish/vendor_completions.d/`), so fish loads it automatically once the
package is installed — no separate completion wiring required.

Tailscale's node identity lives in `/var/lib/tailscale/tailscaled.state`, not in
this repo — it cannot be expressed declaratively, because the node key is
generated at registration. `nixos-rebuild` preserves that file, so rebuilding
never creates a duplicate node. A fresh install or a recreated VM starts with an
empty `/var`, so `tailscale up` registers a *new* node; the old one still holds
the name, the new one is suffixed (`nixos-1`), and MagicDNS keeps resolving
`nixos` to the stale, offline node — so inbound SSH and ping to it simply hang.

To keep the same identity across a reinstall, preserve and restore that file:

```sh
sudo cp /var/lib/tailscale/tailscaled.state ~/tailscaled.state.bak      # before
sudo install -Dm600 ~/tailscaled.state.bak \
  /var/lib/tailscale/tailscaled.state                                   # after, before `tailscale up`
```

Failing that, delete the stale node in the Tailscale admin console *before*
running `tailscale up`, so the new registration reclaims the name. Disabling key
expiry on the node stops it lapsing while the VM is powered off.

Home Manager is integrated as a NixOS module, so the whole system (including
the per-user environment) is built and switched in one `nixos-rebuild`. The
fish configuration is fully managed here, having replaced an earlier GNU Stow
setup; `home/default.nix` sets `backupFileExtension` and the fish files use
`force = true` so activation cleanly supersedes any leftover stow symlinks.

Interactive fish shells launch byobu automatically (`home/martin/fish.nix`),
context-aware: a shell starting at `~` (a normal terminal launch) attaches
byobu as before; one starting anywhere else was opened *at* that directory
(Files' "Open Terminal Here"), so it hands off — it creates a byobu window at
that directory in the running session and closes itself, keeping everything in
the one byobu terminal (or starts byobu there if none is running). JetBrains
IDE terminals (`$TERMINAL_EMULATOR`) stay plain fish at the project root. The
init also guards against recursion — byobu starts tmux, whose nested fish has
`$TMUX` set and so skips the re-exec — and against having no controlling tty, so
scp/rsync and editor-embedded shells are left alone.

## Remote sshfs mounts

Remote filesystems are mounted over sshfs under `~/mounts`, defined in
`home/martin/mounts.nix`:

| Unit | Remote | Mountpoint | At login? |
| --- | --- | --- | --- |
| `sshfs-waldorf` | `martin@waldorf:/home/martin` | `~/mounts/waldorf` | yes (not on `animal`) |
| `sshfs-lg1` | `bw://sshmount-lg1` | `~/mounts/lg1` | no |
| `sshfs-lg2` | `bw://sshmount-lg2` | `~/mounts/lg2` | no |
| `sshfs-sm_mount` | `bw://sshmount-sm_mount` | `~/mounts/sm_mount` | no |
| `sshfs-ia` | `backup:/interneta` | `~/mounts/ia` | no |

A host can leave a mount out completely by naming it in
`sshfsMounts.exclude` (the option is declared in `modules/nixos/mounts.nix`):
no unit, no mountpoint, and `sshmount` does not know it. `animal` excludes
`waldorf`, which is the other Linux on its own disks and so is never running
at the same time. `animal` also has one local mount there: the older ext4
home partition on its first NVMe drive is an ordinary boot-time mount at
`~/mounts/central_home`, declared in `hosts/animal/central-home.nix`, which
also links `~/Documents`, `~/Music`, `~/Pictures` and `~/Dropbox` onto the
folders of the same name under `martin/` there
(`journalctl --user -u central-home-links`).
Its 16TB hard drive, an NTFS volume it shares with Windows, is a boot-time
mount too, but at `/srv/storage` (`hosts/animal/storage.nix`), with
`~/mounts/storage` only a link to it: nothing under `/home/martin` can be
reached by a service's own account, and that drive holds the media library
Jellyfin serves.

## Jellyfin on animal

`animal` runs a Jellyfin media server (`hosts/animal/jellyfin.nix`) at
`http://animal:8096`, over the library in `/srv/storage/Library`. It answers
machines on the home network (192.168.1.0/24) and machines on the tailnet,
and nobody else: the firewall rule goes by where a connection comes from, so
one passed in from the internet by the router gets no answer either.
`tests/animal_jellyfin_vm.nix` (its header says how) boots a small network
to try exactly that.

Jellyfin only runs with the drive mounted, so that it never mistakes a
missing drive for an emptied library. If it is not running, look at the
mount first (`systemctl status srv-storage.mount`): Windows leaves the
volume unmountable when it hibernates, which its Fast Startup does on every
shutdown unless turned off. Jellyfin's own settings (accounts, libraries,
transcoding on the graphics card) are made in its web interface and kept in
`/var/lib/jellyfin`, not in this repository.

## A language model on animal

`animal` runs [Ollama](https://ollama.com) (`hosts/animal/ollama.nix`) with
one model, Qwen 3.8 (`qwen3.8:latest`: 27 billion parameters, 18GB), on its
graphics card. The way in is Ollama's OpenAI-compatible API:

    http://animal:11434/v1

with `qwen3.8:latest` as the model and anything at all as the API key, which
Ollama does not check. For example:

    curl http://animal:11434/v1/chat/completions -H 'Content-Type: application/json' \
      -d '{"model": "qwen3.8:latest", "messages": [{"role": "user", "content": "Hello"}]}'

It answers this machine and machines on the tailnet, and no other network:
Ollama listens on every interface but its port is not opened in the
firewall, which lets Tailscale in for everything.
`tests/animal_ollama_vm.nix` (its header says how) boots a small network to
try exactly that. Ollama has no accounts or passwords, so everything on the
tailnet can use it.

The model is downloaded the first time the service starts (to
`/var/lib/ollama`), loaded onto the card at every boot, and kept there, so
no request waits for it to be read off the disk. Two things follow from the
card having 32GB:

- **The context is capped** at 65536 tokens (`contextLength` in the
  module), where the model itself would take 262144. The context lives on
  the card beside the model, and the card also carries the desktop and the
  transcription model: at 65536 the model takes 22.5GB and about 5GB of the
  card is left over, and at twice that it no longer fits. The module has
  the measurements, and what to change to trade a little accuracy for a
  longer context. Requests are served one at a time, each with the whole of
  it. A request longer than the cap is not refused: Ollama drops the start
  of it to make it fit, and says nothing.
- **The card stays nearly full** while the model is loaded. Two fish
  functions, which work from any machine on the tailnet, give the memory
  back and take it again:

      qwenunload      # unload the model, freeing the card
      qwenload        # load it again, and say how much of it is on the card

  Unloaded, the model comes back with `qwenload`, with the next request
  anything makes of it, or when `animal` restarts. `nvidia-smi` shows what
  is on the card; `ollama ps` (on `animal`) shows what Ollama has loaded,
  and whether all of it is on the card (`100% GPU`).

`journalctl -u ollama -u ollama-model-loader -u ollama-preload` has the
download and the loading, if the model is not there after a boot.

## SSH into animal

Every machine runs sshd with passwords off (`modules/nixos/security.nix`),
so a key on the list in `modules/nixos/users.nix` is the only way in.
`animal` has a list of its own (`hosts/animal/ssh.nix`), holding one key:
the laptop's post-quantum one, an ML-DSA-44 + Ed25519 hybrid
(`ssh-mldsa44-ed25519`, which needs OpenSSH 10.6 at both ends). That is
also the only kind of key `animal` accepts: an Ed25519 or RSA key is turned
away even if it is on the list. To let another machine in, make it a key of
that kind (`ssh-keygen -t mldsa44-ed25519`), add the public half to the
list and rebuild.

The list in the repository is the whole of it. Elsewhere sshd also reads
`~/.ssh/authorized_keys`; on `animal` it does not, so a key added there by
hand does nothing.

The rest of the connection is held to the same standard. The session's keys
are agreed only by an exchange with a post-quantum half (ML-KEM or NTRU
Prime, each paired with X25519), with no older exchange to fall back on, so
a client too old for those cannot connect at all. And `animal` proves who it
is with a post-quantum host key, `/etc/ssh/ssh_host_mldsa44_ed25519_key`,
and no other. A machine that knows `animal` only by the RSA or Ed25519 key
it was installed with refuses to connect ("host key has changed"): remove
its record with `ssh-keygen -R animal`, connect, and compare the
fingerprint it shows with the output of
`ssh-keygen -lf /etc/ssh/ssh_host_mldsa44_ed25519_key.pub` on `animal`.

`tests/animal_ssh_vm.nix` (its header says how) boots two small machines
and tries each of these: which keys get in, and what is turned away.

## Dropbox on animal

`animal` runs the official Dropbox client (`hosts/animal/dropbox.nix`) as a
user service, `dropbox`, which comes up with the desktop and puts its icon
in the tray. Its folder is not a new one: `~/Dropbox` is a link onto
`~/mounts/central_home/martin/Dropbox`, the copy the Ubuntu install on the
same machine already keeps, so there is one copy on disk and nothing to
fetch again.

The service is meant to be the only way the client is started — there is
no launcher and no `dropbox` command — because it checks the folder first. It does not
start unless the volume is mounted and `~/Dropbox` is that link; started
without them, the client would find its folder gone, or begin fetching all
of it into the home directory. When it holds back it says why
(`journalctl --user -u dropbox`), and `systemctl --user start dropbox`
tries again. `tests/animal_dropbox_vm.nix` (its header says how) tries each
case on a running system, with a stand-in for the client.

Two things are not in this repository:

- **The client itself.** nixpkgs' `dropbox` is a wrapper: on its first run
  it downloads the client from Dropbox into `~/.dropbox-dist`, where the
  client then keeps itself up to date.
- **The account.** On that first run the client opens a browser to sign in;
  nothing is synchronised until that is done. Leave the folder where it
  proposes, `~/Dropbox`; it should then go through the files already there
  instead of downloading them. If it refuses a folder that already exists,
  give it `~/mounts/central_home/martin` as the place to put its `Dropbox`
  folder, which is the same one. None of this can be tried by the tests: it
  needs the account.
- **Two of the client's preferences.** Turn off "Start Dropbox on system
  startup": that is the client starting itself at login, without the
  service's checks. (Its login entry, `~/.config/autostart/dropbox.desktop`,
  is also held off by `dropbox.nix`, but the preference is the sure way.)
  And selective sync is each client's own: if Ubuntu's leaves folders out,
  leave the same ones out here, or this client fetches them into the shared
  folder and Ubuntu's finds folders it was told not to have.

Ubuntu's client and this one share the folder but each keeps its own record
of what it has synchronised, and neither knows what the other did. Usually
that is harmless: whichever starts finds the files already as Dropbox has
them. It shows when something changed elsewhere in between. A file deleted
on another device after one client fetched it is, to the other client, a
file that has newly appeared, and is sent back up; a file changed on
another device likewise can come out as a "conflicted copy" beside the
newer one. Nothing is lost that way, but things return. The first sign-in
here is the same case at its largest, the copy on the volume being as old
as Ubuntu's last run: start Ubuntu and let its client finish before signing
in here, so that the folder is current when this client first reads it.
(The rebuild that brings the client in also starts it, sign-in window and
all; that window can wait.)

The `bw://` remotes are Bitwarden secure-note references: `sshmount`
resolves every one in a single `bw unlock` (one master-password prompt per
session) into a tmpfs cache wiped at logout, so the real `host:path` values
never appear in this repo. Each referenced item is a Secure Note whose body
is the literal `host:path`; the CLI needs a one-time `bw login`, and a
`bw sync` after a note changes. Because `bw` can only unlock interactively,
starting a `bw://` unit directly with systemctl before `sshmount` has filled
the cache fails (and retries) rather than prompting. The NAS paths
(including `ia`'s) are relative to the Synology SFTP chroot, which exposes
DSM shared folders at `/` rather than the real filesystem — `/volumeX`
paths do not exist over SFTP.

Each mount is a systemd *user* service running sshfs as martin. The waldorf
mount starts with the graphical session; the NAS mounts never start on their
own and are mounted on demand, without root, via the `sshmount`/`sshumount`
helpers (generated in `home/martin/mounts.nix` from the same mount list, so
they cannot drift; plain `systemctl --user start/stop sshfs-<name>` works
too). An argument may be a bare mount name or any path ending in one:

```sh
sshmount lg1              # mount one
sshmount ~/mounts/lg1     # same
sshmount                      # mount everything
sshumount lg1             # unmount one
sshumount                     # unmount everything
```

`sshmount` waits up to ten seconds for the mounts to appear and then reports
per mount; anything not yet connected keeps retrying inside its unit.

A unit never mounts for a host that is not answering. sshfs mounts the FUSE
filesystem first and connects second, so while ssh is still trying, the
mountpoint is a filesystem nobody serves and every `stat()` of it blocks —
and GNOME stats every mount as the session starts. One unreachable
at-login mount used to hold the desktop back for most of a minute after
login. Each unit now makes a bare TCP connection to the host's ssh port
first (resolved through `ssh -G`, so aliases and ports are honoured) and
simply fails, to be retried with backoff, if nothing answers; `ConnectTimeout`
bounds the wait after that.
`sshumount` stops the unit (which also halts a still-retrying one) and falls
back to `fusermount3 -uz` for a mount made by hand.

They are deliberately *not* fstab entries (`fileSystems` with `noauto,user`):
a user-invoked fstab mount runs the FUSE helper — and therefore ssh — as
root, and authentication here comes from martin's Bitwarden SSH agent, whose
socket is user-owned and only serves same-user clients in the desktop
session. Running sshfs as martin instead needs no root at any point (FUSE's
setuid `fusermount3` wrapper does the privileged part) and picks up the agent
naturally. The corollary is that mounting requires Bitwarden to be running
and unlocked; an attempt made while it is locked fails quietly and the unit
retries — every 15 s at first, backing off exponentially to every 10 min
while the failures persist (`BatchMode=yes` stops ssh falling back to an
interactive password prompt). Because they are user services started after
`graphical-session.target`, an unreachable host can never hang boot or login.

The mountpoints themselves are created at every boot, owned by martin, by
systemd-tmpfiles rules in `modules/nixos/mounts.nix`, which mirrors the mount
list in `home/martin/mounts.nix` — keep the two in sync when adding a mount
(drift is non-fatal: each service also `mkdir -p`'s its own mountpoint). The
NAS hostnames resolve over Tailscale MagicDNS, so the tailnet must be up for
those mounts to connect.

## CIFS shares

Four CIFS shares are ordinary `/etc/fstab` entries on every machine
(`modules/nixos/cifs-shares`). None mounts on its own (`noauto`), so nothing
waits for a server at boot or login; `user` lets martin mount and unmount one
without sudo:

```sh
mount ~/mounts/shares/lg1
umount ~/mounts/shares/lg1
```

Where the shares live, and where they are mounted, is not in this repository.
The module holds only a template: a slot for each share (`sh`, `lg1`, `lg2`,
`ia`) with the credentials file it logs in with and the protocol version it
speaks. The address and the mountpoint of each slot come from a file on the
machine itself, `~/.config/nixos/mounts.env`, which is never committed:

```sh
LG1_SHARE=192.0.2.11/share-two             # host/share, without the leading //
LG1_MOUNTPOINT=/home/martin/mounts/shares/lg1
```

`modules/nixos/cifs-shares/mounts.env.example` is the file to copy on a new
machine (`chmod 600` the copy). The two halves are merged when the system is
built, with these consequences:

- A flake build may not ordinarily read a file outside the flake, so the
  rebuild has to be run with `--impure`. The build scripts below pass it. A
  build without it cannot see the file and behaves as if it were missing.
- A machine with no file still builds: it has no shares, and the build prints
  a warning saying so. A file that leaves a slot's two lines out gives a
  machine without that share (and a warning naming it), which is how one
  machine does without a share the others have.
- The addresses are kept out of the repository, not hidden from the machine:
  they are in the `/etc/fstab` of the built system, in the Nix store, readable
  by its users as any fstab is.

The mountpoint directories, and any directory between them and the home
directory, are created at boot, owned by martin (systemd-tmpfiles, like the
sshfs mountpoints). Each share logs in with a credentials file of its own,
named after its slot: `~/mounts/.shcred`, `.lg1cred`, `.lg2cred` and
`.iacred` (`username=` and `password=` lines, mode 600). Those are likewise
kept on the machine only, and are read when a share is mounted, so changing
one needs no rebuild.

These are fstab entries where the sshfs mounts above are deliberately not,
because the reason does not carry over: a share logs in with a credentials
file rather than a key held by the desktop session's SSH agent, so it does not
matter that the mount helper runs outside that session. `mount.cifs` is
installed setuid for the purpose, since `mount` gives up root before running a
filesystem's helper for an ordinary user.

That `mount.cifs` is built against libcap-ng rather than libcap, which is
what nixpkgs builds it against. The libcap build cannot do a `user` mount that
names a credentials file: it drops every capability and then fails to get back
the one it reads the file with, stopping with `Unable to set current process
capabilities: Operation not permitted` and a misleading `error 2 (No such file
or directory) opening credential file`. `tests/cifs_shares_vm.nix` (its header
says how) boots a machine with the module beside one serving a share, and
mounts, writes to and unmounts it as an ordinary user.

## NAS boxes

Three commands, on every machine and from any directory, for the NAS boxes
on the home network. None needs root.

```sh
naswake lg      # wake the box called lg by Wake-on-LAN
naswake         # wake all of them
nasoff lg       # shut lg down over ssh
nasoff          # shut all of them down
nasstatus       # a screen showing what the API knows of each
```

`nasstatus` has a row for each box: whether it is on, its address on the
home network, whether its ssh port answers and how many of its shares are
mounted on `animal`. `w` wakes the selected box, `s` shuts it down (it asks
first), `m` mounts its shares on `animal` and `u` unmounts them, `r` looks
again at once and `q` quits.

Waking a box, finding it and logging in to it all happen on the home
network, and `animal` is the machine that is on it. So the commands do none
of that themselves: they ask an API on `animal`, over the tailnet, and it
does the work. They therefore behave the same on every machine, `animal`
included, and need `animal` to be up and reachable; if it is not, they say
that the API could not be reached and do nothing.

The screen finds nothing out for itself either. The API keeps every column
up to date, whether or not a screen is open:

- every 15 seconds it pings each box and reads what is mounted. A box's ssh
  port is tried only when a ping shows the box has come on or gone off, and
  not otherwise;
- after anything is done to a box (a wake, a shutdown, a mount) it looks
  again before it next answers;
- `r` has it look at every box in full, ssh ports and all.

The screen asks the API what it knows every five seconds, and shows that
with the time the API last looked. Asking sends nothing to the boxes.

### The boxes

The boxes are listed in `home/martin/nas/nas_devices.json`:

```json
{
  "mac_addresses": { "lg": "00:11:22:aa:bb:cc", "sh": "00:11:22:aa:bb:dd" },
  "ip_addresses":  { "lg": "192.168.1.20" },
  "mountpoints":   { "lg": ["lg1"], "sh": ["sh", "lg2"] }
}
```

`mac_addresses` names each box and gives what its wake-up packet is made
from. `ip_addresses` gives a box's address on the home network, which is
where it is looked for and logged in to. A box left out of it is found by its
MAC address instead: the API looks the address up in the kernel's
neighbour table, after sending one packet to every address on the network if
the box is not in it yet. That search is hundreds of packets, so keeping
itself up to date the API makes it only every five minutes, and in between
tries the address the box last answered at (believing an answer only if it
comes from the box's own MAC address). A box that has never been found
since `animal` started, or that comes back at a new address, can therefore
take up to five minutes to show as on; `r` searches at once. A box with an
address in the file is not searched for at all. A Tailscale address is
refused there, since the point is to reach the boxes without Tailscale.

The API reads the file; the commands get the list from the API. So a change
to it takes effect when `animal` is rebuilt, for every machine at once. Home
Manager also puts a copy at `~/mounts/.nas_devices.json`, beside the
credentials files of the shares the boxes serve, for reference.

`mountpoints` says which mounts are shares on which box, so
that `m` and `u` can mount and unmount them a box at a time; a box can have
several. An entry is the name of a slot of the [CIFS shares](#cifs-shares)
(`sh`, `lg1`, `lg2`, `ia`), and where that slot is mounted is read from each
machine's own private `~/.config/nixos/mounts.env`, so the paths stay out of
the repository here as they do there. A full path (`/mnt/films`) can be given
instead, for a mount that is not one of those. Each share is mounted with
`mount <mountpoint>` and so has to be in `/etc/fstab` with the `user` option,
as the CIFS shares are.

`m` and `u` mount and unmount on `animal`, wherever the screen is, and the
Mounted column counts `animal`'s; the shares of the machine the screen is on
are mounted there by hand (`mount <mountpoint>`). Nothing is mounted from a
box that is not on, and `u` works whether it is on or not. Shutting a box
down, from the screen or with `nasoff`, unmounts its shares first, so that
none is left pointing at a server that has gone: on the machine the command
is typed on, and then on `animal`. If one will not unmount on either, the
box is left on.

### The API

```
http://animal/nas
```

from `animal` itself and from the tailnet, and from nowhere else.

| | |
| --- | --- |
| `GET /boxes` | the boxes as the devices file has them, and with each what the API last saw of it: `on`, `local_address`, `ssh` and its `shares` on `animal` with whether each is mounted. `as_of` is when it looked. Answered from what it knows; `?look=full` looks again first |
| `GET /boxes/status` | which are on, at what address, and whether ssh answers, found out there and then (`?probe=ping`: by ping alone; `?name=lg&name=sh`: only these) |
| `GET /boxes/shares` | which of `animal`'s own shares of each box are mounted, likewise |
| `POST /boxes/{name}/wake` | send the box's wake-up packet |
| `POST /boxes/{name}/shutdown` | unmount `animal`'s shares of it, then log in and shut it down |
| `POST /boxes/{name}/mount` | mount its shares on `animal` |
| `POST /boxes/{name}/unmount` | unmount them |
| `POST /boxes/wake`, `/boxes/shutdown`, `/boxes/mount`, `/boxes/unmount` | the same for every box |

A `POST` that was allowed is answered `200` with how it went for each box,
under `results` by name: `ok` says whether it was done, and the rest what
was done or why not. One box failing does not hide how the others went.

**Looking is open** to whoever can reach the API: any machine on the
tailnet can see which boxes there are, their MAC addresses and whether they
are on.

**Anything that makes something happen has to be signed with an SSH key.**
There is no password or token. The command signs the request (its method and
path, the time, and a random number) with `ssh-keygen -Y sign` and this
machine's key for logging in to `animal`, `~/.ssh/id_mldsa44_ed25519`; the
API checks the signature with `ssh-keygen -Y verify`. The keys it accepts are
the ones that may log in to `animal` (`hosts/animal/ssh.nix`) and `animal`'s
own, so who may act is changed by changing who may log in, and rebuilding
`animal`. A signature is good for that one request, for five minutes, once: a
request that is not signed, is signed with another key, or is sent a second
time is answered `401` and does nothing. Nothing secret is kept on `animal`
and nothing secret crosses the network, so there is nothing to rotate; to
shut a key out, take it off the list.

The key must need no passphrase. Signing never asks for one, on the
terminal or in a window: a key that has one is an error that says so.
`NAS_API_KEY` names another key to sign with, and `NAS_API` another address
for the API.

The API speaks plain HTTP. On the tailnet that travels inside WireGuard,
which encrypts it and knows both ends. A machine that is not on the tailnet
and finds something else answering to the name `animal` would send its
request there in the clear: what could be learned from it is which box was
to be woken or shut down, and what could be done with it is to pass that
same request on to the real API within five minutes.

### On animal

The API is the same program, `home/martin/nas`, run in a Docker container
(`hosts/animal/nas-api.nix`, `home/martin/nas/compose.yml`). It is one of
two Docker Compose stacks that start at boot, each a systemd unit
(`hosts/animal/compose-stacks.nix`):

```sh
systemctl status nas-api-stack traefik-stack
journalctl -u nas-api-stack        # what the API logs
sudo systemctl restart nas-api-stack
```

Their images are built by Nix with the rest of the system and loaded into
Docker when the units start, so nothing is downloaded at boot.

The other stack is [Traefik](https://traefik.io) (`hosts/animal/traefik.nix`),
the proxy that is the way in: it listens on port 80 and hands
`http://animal/nas/…` to the API. Traefik watches Docker and serves any
container whose labels ask for it, so another API can be added later without
touching Traefik; the header of `hosts/animal/traefik.nix` has the labels to
give it. Port 80 is not opened in the firewall, so only the tailnet, which is
let in for everything, and `animal` itself can reach it. For the same reason
no stack publishes a port (`ports:` in a compose file): Docker opens a
published port to every network the machine is on, round the firewall.

The API's container is on the machine's own network, because it has to
broadcast on the home network and talk to the boxes there; it listens on
`127.0.0.1` only, where Traefik finds it. It runs as martin with no
privileges. Two things it cannot do from in there are done for it:

- **Mounting.** A helper outside the container mounts and unmounts
  `animal`'s shares. systemd starts one, as martin, for each connection to a
  socket only martin may open (`nas-mounts.socket`), and it touches only
  what `/etc/fstab` lets a user mount. The API can do no more on `animal`
  than martin can at a prompt.

- **Logging in to a box.** martin's own SSH keys are handed out by a
  password manager to a desktop session with someone at it, which a service
  started at boot is not. So the API has a key of its own, made the first
  time it starts. **Each box has to be told to accept it, once**: add the
  line that

  ```sh
  cat /var/lib/nasboxes/.ssh/id_ed25519.pub     # on animal
  ```

  prints to `~/.ssh/authorized_keys` of martin on the box. Until then a
  shutdown fails with "Permission denied".

Shutting a box down is an ssh login, as martin, at the box's address on the
home network, that runs `sudo shutdown -h now` (plain `shutdown -h now` if
the login is root). The login has to be allowed to run that through sudo
without a password, because nothing here can type one; if sudo asks, the
shutdown fails and says so. The box's host key is remembered under its name
(in `/var/lib/nasboxes/.ssh/known_hosts`), accepted the first time and
checked from then on. A box that is already off is left alone, which is not
an error. A box counts as on when it answers at its local address: on the
ssh port, or failing that to a ping.

### The program and its tests

The commands are fish functions (`home/martin/functions/naswake.fish`,
`nasoff.fish`, `nasstatus.fish`) that run the program with uv. Home Manager
links it to `~/.local/share/nasboxes`; that copy is read-only, so uv keeps
its virtualenv in `~/.cache/nasboxes`. The first run on a machine fetches
Textual, which the status screen is built on, and so needs the network; later
runs do not.

`tests/nas_test.sh` runs the program's tests and then the three functions.
The tests replace the network with a made-up one
(`home/martin/nas/tests/fakelan.py`) whose boxes a wake-up packet turns on
and a shutdown turns off, and put the real API in front of it, so the
commands are tried through the API and nothing real is woken or shut down.
`tests/animal_nas_api_vm.nix` (its header says how to run it) boots the
whole of it in virtual machines: Traefik and the API on one, a box on its
home network, another machine on the tailnet running the commands, and a
stranger who gets no answer.

## Rebuilding

Three hardware environments build from this flake, each with a script in
`scripts/` (on PATH on NixOS machines; see `scripts/README.md`):

The aarch64 Parallels guest on the Mac:

```sh
build_aarch64_mac.sh        # sudo nixos-rebuild switch --impure --flake ~/nixos#nixos
```

A new machine is set up once with `install.sh`, run on a base NixOS install:
it asks for the hostname, finds the hardware scan, detects the processor and
graphics card, writes `hosts/<hostname>/` and offers to build and switch
(details in `AMD64.md`).

A bare-metal machine after that; the flake
output is the machine's hostname, which is its directory name under `hosts/`:

```sh
build_amd64_metal.sh        # sudo nixos-rebuild switch --impure --flake ~/nixos#$(hostname)
```

Each script refuses to run on the wrong architecture, and `update.sh` picks
the right one for the machine it is run on. `--impure` is there so that the
build can read the machine's private mounts file (see "CIFS shares" above);
nothing else in the configuration depends on it. Update inputs with
`nix flake update` (commit the resulting `flake.lock`).

All the machines are meant to stay the same system. After changing anything
that might be hardware-specific, run `check_hosts.sh` on any machine: it
evaluates every host (building nothing) and checks they still have the same
packages, home files, user services and settings, apart from a short,
explicit list of differences in `tests/hosts.nix`.

## Testing in a VM

The `nixos-vm-x86` flake output rebuilds the same configuration for x86_64 so
config changes can be test-driven in a local QEMU VM on any x86_64 Linux host
with Nix and KVM, before touching the real machine. The VM runs headless with
its display served over SPICE (settings in `modules/nixos/vm.nix`; VM-only
login password `nixos`):

```sh
build_x86_vm_spice.sh       # build the VM runner
vm_start.sh                 # boot it in the background
spice_vm_connect.sh         # view it: remote-viewer spice://127.0.0.1:5930
vm_shutdown.sh              # graceful ACPI power-off
```

None of this affects the real systems: the VM variant and the `nixos-vm-x86`
output evaluate separately, and the real hosts' derivations are unchanged by
them.
