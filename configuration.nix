# 100% Reproducible Unified NixOS Configuration
# Everything in ONE single configuration file for any computer.

{ config, options, pkgs, lib, username, inputs, ... }:

let
  # `rebuild`: switch to the configuration in ~/dotfiles; extra arguments go to
  # nixos-rebuild (e.g. `rebuild --show-trace`). Works in every terminal, also
  # in T3 Code's: T3 Code runs in a bubblewrap sandbox (appimageTools), which
  # sets no_new_privs, so the setuid sudo refuses to run there. In that case
  # the systemd user manager, outside the sandbox, starts sudo, which asks for
  # the password in the same terminal.
  rebuild = pkgs.writeShellApplication {
    name = "rebuild";
    runtimeInputs = [ pkgs.gnugrep config.systemd.package ];
    text = ''
      cmd=(/run/wrappers/bin/sudo /run/current-system/sw/bin/nixos-rebuild switch
        --flake "/home/${username}/dotfiles#nixos" "$@")
      if grep -Eq '^NoNewPrivs:[[:space:]]+1$' /proc/self/status; then
        exec systemd-run --user --pty --pipe --quiet --collect "''${cmd[@]}"
      fi
      exec "''${cmd[@]}"
    '';
  };
in
{
  imports = [
    ./hardware-configuration.nix
    ./filesystems.nix
    ./nvidia.nix
    ./iloader.nix
    ./local-ai.nix
    ./kdeconnect.nix
  ];

  # Bootloader EFI settings
  boot.loader.systemd-boot.enable = true;
  # Keep the EFI partition from filling up: every generation can bring its own
  # kernel and initrd (the latest kernel is updated often)
  boot.loader.systemd-boot.configurationLimit = 5;
  boot.loader.efi.canTouchEfiVariables = true;

  # Latest Linux kernel
  boot.kernelPackages = pkgs.linuxPackages_latest;

  # Networking
  networking.hostName = "nixos";
  networking.networkmanager.enable = true;
  networking.networkmanager.plugins = [ pkgs.networkmanager-openvpn ];

  # Flow Desktop (flow-desktop.nix): Linked devices and "Play on" talk to Flow
  # for Android directly over the home network. TCP 47900 carries linked
  # devices, 47901 pairing while a code is on screen; UDP 5353 is mDNS, which
  # the devices use to find each other.
  networking.firewall.allowedTCPPortRanges = [ { from = 47900; to = 47901; } ];
  networking.firewall.allowedUDPPorts = [ 5353 ];
  networking.networkmanager.dispatcherScripts = [
    {
      source = pkgs.writeText "htl-storage-dispatcher" ''
        #!/bin/sh
        if [ "$2" = "down" ] || [ "$2" = "vpn-down" ]; then
          if ${pkgs.util-linux}/bin/mountpoint -q /mnt/school/MEDT; then
            ${pkgs.util-linux}/bin/umount -l /mnt/school/MEDT || true
          fi
        fi
      '';
      type = "basic";
    }
  ];

  # HTL SSD Storage (MEDT) via systemd automount + short timeout
  fileSystems."/mnt/school/MEDT" = {
    device = "//htl-ssd-storage01.htl-vil.local/MEDT";
    fsType = "cifs";
    options = [
      "x-systemd.automount"
      "noauto"
      "soft"
      "x-systemd.idle-timeout=60"
      "x-systemd.device-timeout=5s"
      "x-systemd.mount-timeout=5s"
      "uid=1000"
      "gid=100"
      "vers=3.0"
      "credentials=/etc/nixos/smb-secrets"
    ];
  };

  # File systems (Btrfs with zstd, subvolumes home and nix), the swap partition
  # and resume from hibernation are declared in filesystems.nix by label.

  # ZRAM swap for memory efficiency and stability (used first, higher priority)
  zramSwap.enable = true;

  # Time & Locales
  time.timeZone = "Europe/Vienna";
  i18n.defaultLocale = "en_US.UTF-8";
  i18n.extraLocaleSettings = {
    LC_ADDRESS = "de_AT.UTF-8";
    LC_IDENTIFICATION = "de_AT.UTF-8";
    LC_MEASUREMENT = "de_AT.UTF-8";
    LC_MONETARY = "de_AT.UTF-8";
    LC_NAME = "de_AT.UTF-8";
    LC_NUMERIC = "de_AT.UTF-8";
    LC_PAPER = "de_AT.UTF-8";
    LC_TELEPHONE = "de_AT.UTF-8";
    LC_TIME = "de_AT.UTF-8";
  };

  # Display Server & Desktop Environment (Plasma 6)
  services.xserver.enable = true;
  services.xserver.excludePackages = [ pkgs.xterm ];
  services.displayManager.sddm.enable = true;
  services.desktopManager.plasma6.enable = true;

  # Exclude default bloated KDE applications
  environment.plasma6.excludePackages = with pkgs.kdePackages; [
    elisa
    gwenview
    kate
    khelpcenter
    print-manager
  ];

  # Deinstall KDE PIM
  programs.kde-pim.enable = false;

  # Austrian Keyboard Layout
  services.xserver.xkb = {
    layout = "at";
    variant = "";
  };

  # NextKDE / KOS Desktop Shell
  services.kos.enable = true;
  services.kos.weather.enable = false;

  # Ensure CPU/RAM status cell is available even on systems/VMs without ACPI thermal sensors
  systemd.user.services.kos-shell-init = {
    postStart = ''
      if [ -f "$HOME/.config/quickshell/kos/desktop/modules/bar/CpuTemperature.qml" ]; then
        ${pkgs.gnused}/bin/sed -z -i 's/MetricsService.currentMilliC >= 0\s*&& MetricsService.maximum5MinuteMilliC >= 0/(MetricsService.currentMilliC >= 0 \&\& MetricsService.maximum5MinuteMilliC >= 0) || MetricsService.ready/g' "$HOME/.config/quickshell/kos/desktop/modules/bar/CpuTemperature.qml"
      fi
    '';
  };

  # Sound with PipeWire
  services.printing.enable = false;
  services.pulseaudio.enable = false;
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
  };

  # Bluetooth (off on boot, toggleable via Control Center)
  hardware.bluetooth = {
    enable = true;
    powerOnBoot = false;
  };

  # Universal Graphics & Hardware Acceleration (Mesa for Intel, AMD, VirtIO, QEMU)
  hardware.graphics = {
    enable = true;
    enable32Bit = true;
    extraPackages = with pkgs; [
      intel-media-driver
    ];
  };

  # Native Wayland for Chromium-based browsers (Helium) and Electron apps
  environment.sessionVariables = {
    NIXOS_OZONE_WL = "1";
  };

  # User account
  users.users.${username} = {
    isNormalUser = true;
    description = username;
    extraGroups = [ "networkmanager" "wheel" "unifi-endpoint" ];
    # Public keys allowed to log in via SSH (one "ssh-ed25519 AAAA... comment" per entry)
    openssh.authorizedKeys.keys = [ ];
  };

  # Dynamic linker for precompiled binaries (e.g. npm packages shipping native binaries)
  programs.nix-ld.enable = true;
  programs.nix-ld.libraries = with pkgs; [
    stdenv.cc.cc
    zlib
    glib
    gtk3
    nss
    nspr
    dbus
    atk
    at-spi2-atk
    cups
    expat
    libdrm
    libxkbcommon
    mesa
    libgbm
    alsa-lib
    pango
    cairo
    libx11
    libxcomposite
    libxdamage
    libxext
    libxfixes
    libxrandr
    libxrender
    libxtst
    libxcb
  ];

  # Deinstall unnecessary browsers & Steam
  programs.firefox.enable = false;
  programs.google-chrome.enable = false;
  programs.steam.enable = false;

  # Helium browser (flake input "helium"): Chromium-based, ships uBlock Origin built in
  programs.helium = {
    enable = true;

    # Upstream adds the flag below as a shell expression, but the generated
    # binary wrapper does not expand it: Helium received the literal text as an
    # extra command-line argument (headless mode fails with "Multiple targets").
    # Drop it and pass the intended flag directly instead. The assert makes the
    # evaluation fail once upstream changes this, so the workaround can go.
    package =
      let
        upstream = options.programs.helium.package.default;
        brokenFlag = ''--add-flags "\''${NIXOS_OZONE_WL:+\''${WAYLAND_DISPLAY:+--ozone-platform-hint=auto}}"'';
      in
      assert lib.assertMsg (lib.hasInfix brokenFlag upstream.preFixup)
        "Helium wrapper changed upstream: remove the preFixup workaround in configuration.nix";
      upstream.overrideAttrs (old: {
        preFixup = lib.replaceStrings [ brokenFlag ] [ "" ] old.preFixup;
      });
    flags = [ "--ozone-platform-hint=auto" ];

    # Chromium enterprise policies: https://chromeenterprise.google/policies/
    policies = {
      # Search: DuckDuckGo as the default search engine
      DefaultSearchProviderEnabled = true;
      DefaultSearchProviderName = "DuckDuckGo";
      DefaultSearchProviderKeyword = "duckduckgo.com";
      DefaultSearchProviderSearchURL = "https://duckduckgo.com/?q={searchTerms}";
      DefaultSearchProviderSuggestURL = "https://duckduckgo.com/ac/?q={searchTerms}&type=list";
      DefaultSearchProviderIconURL = "https://duckduckgo.com/favicon.ico";

      # Startup: reopen the tabs of the last session
      RestoreOnStartup = 1;

      # Bookmarks: managed folder on an always visible bookmark bar
      BookmarkBarEnabled = true;
      ManagedBookmarks = [
        { toplevel_name = "Bookmarks"; }
        { name = "EVW"; url = "https://www.evw.at/"; }
      ];

      # Downloads: always ask where to save a file
      PromptForDownloadLocation = true;

      # The default browser is managed by this configuration (plasma.nix)
      DefaultBrowserSettingEnabled = false;

      # Do not store payment cards in the browser
      AutofillCreditCardEnabled = false;

      # Passwords live in a self-hosted Vaultwarden: install the Bitwarden
      # extension automatically (set the server URL once in the extension)
      # and turn off the built-in password manager.
      # Helium omits the browser version in update requests, so Google's update
      # server answers "noupdate"; Helium's own extension service (the URL Helium
      # rewrites store extensions to) serves the download instead.
      # uBlock Origin is already bundled with Helium.
      ExtensionInstallForcelist = [
        "nngceckbapebfimnlniiiahkandclblb;https://services.helium.imput.net/ext/"
      ];
      PasswordManagerEnabled = false;

      # Only HTTPS: plain HTTP pages show a warning page first
      HttpsOnlyMode = "force_enabled";
    };
  };

  # iLoader for iPhone/iPad (Apple ID sign-in fix, opens when a device is
  # plugged in, never twice) is set up in iloader.nix

  # Blip file transfer (flake input "blip"); starts in the background at login
  programs.blip.enable = true;

  # UniFi Identity Endpoint (version 1.1.7)
  programs.unifi-endpoint = {
    enable = true;
    package = pkgs.unifi-endpoint.overrideAttrs (old: rec {
      version = "1.1.7-28";
      src = pkgs.fetchurl {
        url = "https://fw-download.ubnt.com/data/unifi-endpoint-desktop-app-deb/55c2-linux-1.1.7-28-54b0e439-ddb5-41be-9e6f-56739775cdd9.deb";
        hash = "sha256-mWzVcMMNw+yVID7vC8he92g7mZrePlXK3D3b7XWuWa0=";
      };
    });
  };

  # Some prebuilt tools expect readlink and which in /usr/bin
  systemd.tmpfiles.rules = [
    "L+ /usr/bin/readlink - - - - ${pkgs.coreutils}/bin/readlink"
    "L+ /usr/bin/which - - - - ${pkgs.which}/bin/which"
  ];

  # Allow unfree packages
  nixpkgs.config.allowUnfree = true;

  # Overlays (KWalletManager removal, wireguard-tools PATH fix)
  nixpkgs.overlays = [
    (final: prev: {
      kdePackages = prev.kdePackages.overrideScope (kfinal: kprev: {
        kwalletmanager = prev.emptyDirectory;
      });
      wireguard-tools = prev.wireguard-tools.overrideAttrs (old: {
        postFixup = ''
          substituteInPlace $out/lib/systemd/system/wg-quick@.service \
            --replace-warn /usr/bin $out/bin
          for f in $out/bin/*; do
            wrapProgram $f \
              --prefix PATH : ${prev.lib.makeBinPath [ prev.coreutils prev.procps prev.iproute2 ]} \
              --suffix PATH : ${prev.lib.makeBinPath [ prev.iptables prev.openresolv ]}
          done
        '';
      });
    })
  ];

  # Nix settings, automatic GC and store deduplication
  nix.settings.experimental-features = [ "nix-command" "flakes" ];

  # At most 4 compiler threads in total (one build at a time, 4 cores each).
  # The default (one build per CPU thread, each using every thread) let up to
  # 16 compilers run while KOS was rebuilt, filled the 8 GiB RAM and froze the
  # desktop. Downloads are not limited by this (max-substitution-jobs).
  nix.settings.max-jobs = 1;
  nix.settings.cores = 4;
  # Builds only get CPU time and disk I/O the desktop does not need
  nix.daemonCPUSchedPolicy = "idle";
  nix.daemonIOSchedClass = "idle";
  nix.optimise.automatic = true;
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 14d";
  };

  # Podman virtualization
  virtualisation.podman = {
    enable = true;
    dockerCompat = false;
  };

  # System Packages (all tools consolidated declaratively)
  environment.localBinInPath = true;
  environment.systemPackages = with pkgs; [
    rclone
    openssl
    kdePackages.kdialog
    cifs-utils
    # Browser (Helium comes from programs.helium) & communication
    (callPackage ./ladybird.nix { releases = inputs.ladybird-releases; })
    teams-for-linux
    # Office suite. Declared here (not via `nix profile`) so `libreoffice` is on
    # the PATH of kos-platform, which launches apps from the launcher.
    libreoffice
    # Video downloader (official AppImage, see clipgrab.nix)
    (callPackage ./clipgrab.nix { })
    # YouTube client with Flow for Android sync and "Play on" (official .deb,
    # see flow-desktop.nix; scripts/pipepipe-to-flow.py converts PipePipe backups)
    (callPackage ./flow-desktop.nix { })
    # Coding agents (official desktop app, see t3code.nix)
    (callPackage ./t3code.nix { })
    # Antigravity ACP runtime (`agy`), picked up by T3 Code from PATH
    (callPackage ./antigravity.nix { })
    bluez
    bluez-tools
    git
    gh
    glab
    # Desktop & Clipboard utilities
    wl-clipboard
    cliphist
    resvg
    # Development tools
    python3
    nodejs
    claude-code
    pnpm
    postgresql
    podman-compose

    rebuild
    # `update`: update and switch in one step, never leaving a broken flake.lock.
    # Also raises T3 Code (t3code.nix, newest stable GitHub release), the
    # Antigravity CLI (antigravity.nix, Google's update manifest) and Flow
    # Desktop (flow-desktop.nix, newest GitHub release, betas included), which
    # are pinned outside the flake inputs; never downgrades T3 Code or Antigravity.
    # Builds the new system first; if the build fails, the old flake.lock,
    # t3code.nix, antigravity.nix and flow-desktop.nix come back and nothing is switched. On
    # success they are committed and pushed, so the repository stays clean.
    (writeShellApplication {
      name = "update";
      runtimeInputs = [ curl jq rebuild ];
      text = ''
        repo=/home/${username}/dotfiles
        cd "$repo"
        backup=$(mktemp -d)
        trap 'rm -rf "$backup"' EXIT
        pinned="flake.lock t3code.nix antigravity.nix flow-desktop.nix"
        # shellcheck disable=SC2086
        cp $pinned "$backup/"

        # True if version $2 is newer than version $1.
        newer() {
          [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n1)" = "$2" ]
        }

        echo "==> Fetching the newest versions"
        nix flake update

        echo "==> Checking for a new T3 Code release"
        t3_updated=""
        t3_current=$(sed -n -E 's/^  version = "([^"]+)";$/\1/p' t3code.nix)
        if t3_tag=$(curl -fsSL https://api.github.com/repos/pingdotgg/t3code/releases/latest | jq -er .tag_name); then
          t3_latest=''${t3_tag#v}
          if ! [[ $t3_latest =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
            echo "update: unexpected T3 Code tag '$t3_tag', T3 Code stays at $t3_current." >&2
          elif ! newer "$t3_current" "$t3_latest"; then
            echo "T3 Code $t3_current is current."
          else
            t3_url="https://github.com/pingdotgg/t3code/releases/download/v$t3_latest/T3-Code-x86_64.AppImage"
            if t3_hash=$(nix store prefetch-file --json "$t3_url" | jq -er .hash); then
              sed -i -E \
                -e "s|^(  version = )\"[^\"]*\";|\1\"$t3_latest\";|" \
                -e "s|^(    hash = )\"[^\"]*\";|\1\"$t3_hash\";|" \
                t3code.nix
              t3_updated=$t3_latest
              echo "T3 Code: $t3_current -> $t3_latest"
            else
              echo "update: could not download T3 Code $t3_latest, it stays at $t3_current." >&2
            fi
          fi
        else
          echo "update: GitHub not reachable, T3 Code stays at $t3_current." >&2
        fi

        echo "==> Checking for a new Antigravity CLI release"
        agy_updated=""
        agy_current=$(sed -n -E 's/^  version = "([^"]+)";$/\1/p' antigravity.nix)
        agy_manifest="https://antigravity-cli-auto-updater-974169037036.us-central1.run.app/manifests/linux_amd64.json"
        if agy_json=$(curl -fsSL "$agy_manifest") \
          && agy_latest=$(jq -er .version <<<"$agy_json") \
          && agy_url=$(jq -er .url <<<"$agy_json") \
          && agy_hex=$(jq -er .sha512 <<<"$agy_json"); then
          if ! [[ $agy_latest =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && $agy_url =~ ^https://storage\.googleapis\.com/[A-Za-z0-9./_-]+$ && $agy_hex =~ ^[0-9a-f]{128}$ ]]; then
            echo "update: unexpected Antigravity manifest, Antigravity stays at $agy_current." >&2
          elif ! newer "$agy_current" "$agy_latest"; then
            echo "Antigravity $agy_current is current."
          else
            agy_hash=$(nix hash convert --hash-algo sha512 --to sri "$agy_hex")
            sed -i -E \
              -e "s|^(  version = )\"[^\"]*\";|\1\"$agy_latest\";|" \
              -e "s|^(    url = )\"[^\"]*\";|\1\"$agy_url\";|" \
              -e "s|^(    hash = )\"[^\"]*\";|\1\"$agy_hash\";|" \
              antigravity.nix
            agy_updated=$agy_latest
            echo "Antigravity: $agy_current -> $agy_latest"
          fi
        else
          echo "update: Antigravity manifest not reachable, Antigravity stays at $agy_current." >&2
        fi

        echo "==> Checking for a new Flow Desktop release"
        # GitHub's "latest" release is Flow's newest (betas included, nightlies
        # not), so any other tag is an update. sort -V would rank 0.1.0-beta4
        # above 0.1.0, so versions are not compared.
        flow_updated=""
        flow_current=$(sed -n -E 's/^  version = "([^"]+)";$/\1/p' flow-desktop.nix)
        if flow_tag=$(curl -fsSL https://api.github.com/repos/Flow-Tube/Flow-Desktop/releases/latest | jq -er .tag_name); then
          flow_latest=''${flow_tag#v}
          if ! [[ $flow_latest =~ ^[0-9]+\.[0-9]+\.[0-9]+(-(beta|rc)[0-9]*)?$ ]]; then
            echo "update: unexpected Flow Desktop tag '$flow_tag', Flow stays at $flow_current." >&2
          elif [ "$flow_latest" = "$flow_current" ]; then
            echo "Flow Desktop $flow_current is current."
          else
            flow_url="https://github.com/Flow-Tube/Flow-Desktop/releases/download/v$flow_latest/Flow_''${flow_latest}_linux_amd64.deb"
            if flow_hash=$(nix store prefetch-file --json "$flow_url" | jq -er .hash); then
              sed -i -E \
                -e "s|^(  version = )\"[^\"]*\";|\1\"$flow_latest\";|" \
                -e "s|^(    hash = )\"[^\"]*\";|\1\"$flow_hash\";|" \
                flow-desktop.nix
              flow_updated=$flow_latest
              echo "Flow Desktop: $flow_current -> $flow_latest"
              if [[ $flow_current == *-* && $flow_latest != *-* ]]; then
                echo "update: Flow $flow_latest is a stable release. It starts with an empty library" >&2
                echo "update: next to Flow Beta: in Flow Beta export a backup (Settings > Data & Backup)" >&2
                echo "update: and import it in Flow, or let Linked devices fill it from the tablet." >&2
              fi
            else
              echo "update: could not download Flow Desktop $flow_latest, it stays at $flow_current." >&2
            fi
          fi
        else
          echo "update: GitHub not reachable, Flow Desktop stays at $flow_current." >&2
        fi

        echo "==> Test build (the running system is not touched)"
        if ! nix build --no-link "$repo#nixosConfigurations.nixos.config.system.build.toplevel"; then
          for f in $pinned; do cp "$backup/$f" .; done
          echo
          echo "update: the build failed, the old flake.lock, t3code.nix, antigravity.nix and flow-desktop.nix are restored." >&2
          echo "update: your system is unchanged. Error details are above." >&2
          exit 1
        fi

        echo "==> Switching to the new system"
        rebuild

        # shellcheck disable=SC2086
        if ! git diff --quiet -- $pinned; then
          msg="chore: update flake inputs"
          if [ -n "$t3_updated" ]; then
            msg="$msg, T3 Code to $t3_updated"
          fi
          if [ -n "$agy_updated" ]; then
            msg="$msg, Antigravity to $agy_updated"
          fi
          if [ -n "$flow_updated" ]; then
            msg="$msg, Flow Desktop to $flow_updated"
          fi
          # shellcheck disable=SC2086
          git commit -q -m "$msg" -- $pinned
          git push -q || echo "update: push failed, the commit stays local." >&2
        fi
        echo "==> Done"
      '';
    })
  ];

  # Fonts (Apple SF-Pro font collection)
  fonts.packages = [
    (pkgs.runCommand "sf-pro-fonts" {} ''
      mkdir -p $out/share/fonts/opentype
      cp -r ${./fonts/SF-Pro}/* $out/share/fonts/opentype/
    '')
  ];

  # Shell aliases
  programs.bash.shellAliases = {
    update-flake = "cd /home/${username}/dotfiles && nix flake update";
  };

  # Always push to GitHub over SSH (key: ~/.ssh/id_ed25519, created by scripts/install.sh).
  # Fetching stays on https, so public repos also work before the key is on GitHub.
  programs.git = {
    enable = true;
    config.url."git@github.com:".pushInsteadOf = "https://github.com/";
  };

  # SSH server: key-based logins only (keys in users.users.<username>.openssh.authorizedKeys)
  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
    };
  };

  system.stateVersion = "26.11";
}
