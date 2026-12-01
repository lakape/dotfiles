# iLoader: installs apps (SideStore, LiveContainer, IPA files) on an iPhone or
# iPad over USB. It opens by itself when an iOS device is plugged in (or is
# already connected when the desktop starts) and never runs twice: starting it
# again from a device, the app menu or a terminal brings the open window to the
# front instead.
{ pkgs, lib, ... }:

let
  # Apple ID sign-in. Since 2026-11-19 Apple's login server answers HTTP 503
  # ("Service Temporarily Unavailable" for gsa.apple.com/grandslam/GsService2)
  # whenever the client identity (X-MMe-Client-Info) says `macOS;` instead of
  # `Mac OS X;`, which iLoader 2.4.1 does. iLoader 2.4.2 switched to a Mac on
  # macOS 10.12.6, which many accounts refuse as well (-23782 "macOS 10.13 or
  # later is required", -22410, HTTP 403 for the trusted phone numbers). A
  # current Mac with the `Mac OS X` spelling signs in:
  # https://github.com/nab138/iloader/issues/1304 and
  # https://github.com/nab138/iloader/pull/1205. The anisette servers still
  # report the 10.12.6 identity, so iLoader's own override is replaced.
  clientInfo = "<MacBookPro18,3> <Mac OS X;27.2.1;26B131> <com.apple.AuthKit/1 (com.apple.akd/1.0)>";
  userAgent = "akd/1.0 CFNetwork/811.5.4 Darwin/16.7.0";

  # The patch was written for these versions. When nixpkgs ships another one,
  # evaluation stops here: check whether the new version still sends `macOS;`
  # or the 10.12.6 identity (set_client_info_override in
  # src-tauri/src/account.rs), then add the version or remove the patch.
  checkedVersions = [ "2.4.1" "2.4.2" ];

  # Apple also refuses the login (-22410) while the anisette state (the
  # device registration iLoader keeps in the keyring) was created under
  # another identity. iLoader therefore resets it once whenever the identity
  # changes, the same as Settings → Reset Anisette State. The storage is picked
  # the same way as in create_sideloading_storage (secure_storage.rs).
  identityReset = pkgs.writeText "iloader-identity-reset.rs" ''

    // Added by iloader.nix (dotfiles): reset the anisette state once whenever
    // the client identity changes, since Apple refuses a login (-22410) with a
    // state created under another identity.
    fn reset_anisette_state_for_new_identity(app: &AppHandle) {
        use tauri::Manager;

        const IDENTITY: &str = "${clientInfo}\n${userAgent}\n";
        let Ok(dir) = app.path().app_data_dir() else {
            return;
        };
        let marker = dir.join("client-identity");
        if std::fs::read_to_string(&marker).is_ok_and(|identity| identity == IDENTITY) {
            return;
        }
        let reset = if crate::secure_storage::keyring_available() {
            reset_anisette_state().map(|_| ()).map_err(|e| e.to_string())
        } else {
            match std::fs::remove_file(dir.join("anisette_state")) {
                Err(e) if e.kind() != std::io::ErrorKind::NotFound => Err(e.to_string()),
                _ => Ok(()),
            }
        };
        match reset.and_then(|()| {
            std::fs::create_dir_all(&dir)
                .and_then(|()| std::fs::write(&marker, IDENTITY))
                .map_err(|e| e.to_string())
        }) {
            Ok(()) => tracing::info!("Client identity changed, anisette state reset"),
            Err(e) => tracing::warn!("Could not reset the anisette state for the new client identity: {e}"),
        }
    }
  '';

  patched =
    assert lib.assertMsg (lib.elem pkgs.iloader.version checkedVersions)
      "iloader ${pkgs.iloader.version}: check the Apple ID sign-in patch in iloader.nix (see checkedVersions)";
    pkgs.iloader.overrideAttrs (old: {
      postPatch = old.postPatch + ''
        account=src-tauri/src/account.rs

        sed -i -E \
          -e 's|"<[^"]*> <[^"]*> <com\.apple\.AuthKit/1 \(com\.apple\.akd/1\.0\)>"|"${clientInfo}"|' \
          -e 's|user_agent: "akd/1\.0 [^"]*"|user_agent: "${userAgent}"|' \
          "$account"
        if ! grep -qF '"${clientInfo}"' "$account" || ! grep -qF 'user_agent: "${userAgent}"' "$account"; then
          echo "iloader.nix: the client identity override in $account has changed upstream" >&2
          exit 1
        fi

        substituteInPlace "$account" --replace-fail \
          'let mut account = AppleAccount::builder(' \
          'reset_anisette_state_for_new_identity(app); let mut account = AppleAccount::builder('
        cat ${identityReset} >> "$account"
      '';
    });

  # Brings the open iLoader window to the front (KWin script)
  raiseWindow = pkgs.writeText "iloader-raise.js" ''
    for (const window of workspace.windowList()) {
        if (window.resourceClass === "iloader") {
            window.minimized = false;
            workspace.activeWindow = window;
            break;
        }
    }
  '';

  # The `iloader` command: opens iLoader, or brings its window to the front
  # when it is already open. This script holds the lock while iLoader runs;
  # iLoader does not inherit it, so programs it opens (such as the browser for
  # a link) never keep it after iLoader is closed.
  launcher = pkgs.writeShellApplication {
    name = "iloader";
    runtimeInputs = [ pkgs.util-linux pkgs.systemd ];
    text = ''
      exec 9>>"''${XDG_RUNTIME_DIR:?}/iloader.lock"
      if flock --nonblock 9; then
        ${lib.getExe patched} "$@" 9>&-
        exit
      fi

      kwin() {
        busctl --user call org.kde.KWin "$@" 2>/dev/null
      }
      kwin /Scripting org.kde.kwin.Scripting unloadScript s iloader-raise >/dev/null || true
      if script="$(kwin /Scripting org.kde.kwin.Scripting loadScript ss ${raiseWindow} iloader-raise)"; then
        kwin "/Scripting/Script''${script#i }" org.kde.kwin.Script run >/dev/null || true
        kwin /Scripting org.kde.kwin.Scripting unloadScript s iloader-raise >/dev/null || true
      fi
    '';
  };

  # iLoader with the patch, started through the launcher (also by its menu entry)
  iloader = pkgs.symlinkJoin {
    name = "iloader-${patched.version}";
    paths = [ patched ];
    postBuild = ''
      rm "$out/bin/iloader"
      ln -s ${lib.getExe launcher} "$out/bin/iloader"
    '';
    inherit (patched) meta;
  };

  # The usbmuxd in nixpkgs (git 2025-12-06) can hang for good when an iPhone is
  # paired for the first time or re-enumerates: it still accepts connections
  # but never answers, so iLoader stays at "Loading devices" until usbmuxd is
  # restarted. Fixed upstream from 2026-11-20 to 2026-11-25 (usb_disconnect
  # waiting forever, use after free when unplugged during setup, preflight
  # races). Only used while nixpkgs ships an older usbmuxd.
  usbmuxdFixed = pkgs.usbmuxd.overrideAttrs {
    version = "1.1.1+date=2026-11-25";
    src = pkgs.fetchFromGitHub {
      owner = "libimobiledevice";
      repo = "usbmuxd";
      rev = "78a75a31a6c016782a7aeb82cc14b331a7adbc83";
      hash = "sha256-BvG5aePUG0dYzIXbQvGNsjvAKAurYViMNQFKOezaYzc=";
    };
  };

  # Exits successfully when an iPhone or iPad is connected (same product IDs as
  # the udev rule below)
  iosDeviceConnected = pkgs.writeShellScript "ios-device-connected" ''
    for device in /sys/bus/usb/devices/*; do
      [ "$(cat "$device/idVendor" 2>/dev/null)" = 05ac ] || continue
      case "$(cat "$device/idProduct" 2>/dev/null)" in
        12[9a]?) exit 0 ;;
      esac
    done
    exit 1
  '';
  # Apps signed with a free Apple ID stop working after 7 days. Reads the
  # expiry dates of the provisioning profiles straight from the iPhone (no
  # Apple ID needed, only the pairing) and returns one line per profile that
  # expires within the given number of days or has already expired.
  expiryReport = pkgs.writeText "ios-profile-expiry.py" ''
    import datetime, glob, re, sys

    directory, warn_days = sys.argv[1], float(sys.argv[2])
    now = datetime.datetime.now(datetime.timezone.utc)
    lines = []
    for path in sorted(glob.glob(directory + "/*.mobileprovision")):
        data = open(path, "rb").read()
        start, end = data.find(b"<?xml"), data.rfind(b"</plist>")
        if start < 0 or end < 0:
            continue
        xml = data[start:end + 8].decode("utf-8", "replace")

        def value(key):
            match = re.search(r"<key>%s</key>\s*<(?:date|string)>([^<]*)<" % key, xml)
            return match.group(1) if match else None

        # Profiles of a free account are called "iOS Team Provisioning Profile: <bundle id>"
        name, expires = value("Name"), value("ExpirationDate")
        if not name or not expires or not name.startswith("iOS Team Provisioning Profile:"):
            continue
        app = re.sub(r"\.[A-Z0-9]{10}$", "", name.split(":", 1)[1].strip())
        expires = datetime.datetime.strptime(expires, "%Y-%m-%dT%H:%M:%SZ").replace(
            tzinfo=datetime.timezone.utc)
        left = expires - now
        when = expires.astimezone().strftime("%d.%m. %H:%M")
        if left.total_seconds() <= 0:
            lines.append("%s: abgelaufen seit %s" % (app, when))
        elif left.total_seconds() <= warn_days * 86400:
            hours = int(left.total_seconds() // 3600)
            remaining = "%d Std." % hours if hours < 24 else "%d Tage %d Std." % (hours // 24, hours % 24)
            lines.append("%s: noch %s (bis %s)" % (app, remaining, when))
    print("\n".join(lines))
  '';

  # Desktop notification when an app on a connected iPhone/iPad is about to
  # expire (default: 2 days before, EXPIRY_WARN_DAYS changes that). A device
  # that was just plugged in is not ready for a while (usbmuxd pairs it first,
  # a locked iPhone does not answer), so this keeps trying for about 2 minutes.
  expiryCheck = pkgs.writeShellApplication {
    name = "iloader-expiry-check";
    runtimeInputs = [ pkgs.coreutils pkgs.libimobiledevice pkgs.libnotify pkgs.python3 ];
    text = ''
      workdir="$(mktemp -d)"
      trap 'rm -rf "$workdir"' EXIT

      for _ in $(seq 24); do
        checked=0
        for udid in $(timeout 10 idevice_id -l 2>/dev/null || true); do
          mkdir -p "$workdir/$udid"
          rm -f "$workdir/$udid"/*.mobileprovision
          timeout 20 ideviceprovision -u "$udid" copy "$workdir/$udid" >/dev/null 2>&1 || continue
          checked=1
          report="$(python3 -I ${expiryReport} "$workdir/$udid" "''${EXPIRY_WARN_DAYS:-2}")"
          if [ -n "$report" ]; then
            device="$(timeout 10 idevicename -u "$udid" 2>/dev/null || echo iPhone)"
            notify-send --app-name=iLoader --urgency=critical --icon=dialog-warning \
              "$device: Apps bald abgelaufen, jetzt in iLoader neu signieren" "$report"
          fi
        done
        [ "$checked" = 1 ] && exit 0
        sleep 5
      done
      echo "No iPhone answered within 2 minutes (locked, or not trusted yet?)" >&2
    '';
  };

in
{
  environment.systemPackages = [ iloader ];

  # usbmuxd is the service iLoader talks to the device through. It also pairs a
  # new device ("Trust This Computer?") and keeps the pairing record that
  # iLoader needs.
  services.usbmuxd.enable = true;
  services.usbmuxd.package =
    lib.mkIf (lib.versionOlder pkgs.usbmuxd.version usbmuxdFixed.version) usbmuxdFixed;

  # The kernel's apple-mfi-fastcharge driver grabs every Apple USB device the
  # moment it is plugged in. usbmuxd then switches the iPhone to its usbmux
  # configuration at the same time, loses the device ("LIBUSB_ERROR_NO_DEVICE")
  # and never sees it again: idevice_id lists nothing and iLoader says "No device
  # found" until the next plug-in. The driver only adds a charge-limit switch
  # that nobody here uses.
  boot.blacklistedKernelModules = [ "apple_mfi_fastcharge" ];

  # Open iLoader when an iPhone or iPad is plugged in. The product ID range
  # 05ac:12[9a]x is the iOS device range from usbmuxd's own udev rules; Macs use
  # other IDs (190x, 8600) and are ignored. The device asks the user's systemd
  # instance for the service.
  services.udev.extraRules = ''
    ACTION=="add", SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ENV{PRODUCT}=="5ac/12[9a][0-9a-f]/*", TAG+="systemd", ENV{SYSTEMD_USER_WANTS}+="iloader-autostart.service iloader-expiry.service"
  '';

  # Runs only inside the desktop session; a device that is already connected
  # when the desktop starts opens iLoader as well. An iLoader that is already
  # open (from the menu, for example) is brought to the front by the launcher.
  systemd.user.services.iloader-autostart = {
    description = "Open iLoader for a connected iPhone or iPad";
    wantedBy = [ "graphical-session.target" ];
    after = [ "graphical-session.target" ];
    requisite = [ "graphical-session.target" ];
    partOf = [ "graphical-session.target" ];
    # Keep the desktop's PATH (NixOS gives services a minimal one), so iLoader
    # finds xdg-open and the browser for links
    enableDefaultPath = false;
    serviceConfig = {
      ExecCondition = iosDeviceConnected;
      ExecStart = lib.getExe iloader;
    };
  };

  # Checks the expiry dates once per plug-in (and at login when a device is
  # already connected). Silent while every app has more than 2 days left.
  systemd.user.services.iloader-expiry = {
    description = "Warn when apps on a connected iPhone or iPad are about to expire";
    wantedBy = [ "graphical-session.target" ];
    after = [ "graphical-session.target" ];
    requisite = [ "graphical-session.target" ];
    partOf = [ "graphical-session.target" ];
    serviceConfig = {
      Type = "oneshot";
      ExecCondition = iosDeviceConnected;
      ExecStart = lib.getExe expiryCheck;
    };
  };
}
