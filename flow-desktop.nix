# Flow Desktop: privacy-first YouTube and YouTube Music client, the desktop
# companion to Flow for Android (https://github.com/Flow-Tube/Flow-Desktop).
# Not in nixpkgs; packaged from the official `.deb` of the GitHub release,
# which runs on the system's WebKitGTK and GStreamer (the AppImage brings its
# own, 180 MB, and a libwayland that clashes with Mesa).
#
# Betas and release candidates (a tag with "-") install as "Flow Beta"
# (`flow-desktop-beta`) and keep their library apart from a stable "Flow"
# (`flow-desktop`). Moving from one to the other takes a backup: Settings >
# Data & Backup > Export, then Import in the other one.
#
# Update: the `update` command raises `version` and `hash` to the newest GitHub
# release (betas included) on its own. By hand: change `version`, set
# `hash = lib.fakeHash;`, run `rebuild` and copy the hash Nix reports here.
{
  lib,
  stdenv,
  fetchurl,
  dpkg,
  autoPatchelfHook,
  wrapGAppsHook3,
  glib-networking,
  gtk3,
  webkitgtk_4_1,
  libsoup_3,
  cairo,
  gdk-pixbuf,
  glib,
  dbus,
  gst_all_1,
  libayatana-appindicator,
  nodejs,
  xdg-utils,
}:

let
  version = "0.1.0-beta4";
  prerelease = lib.hasInfix "-" version;
  product = if prerelease then "Flow Beta" else "Flow";
  bin = if prerelease then "flow-desktop-beta" else "flow-desktop";
in
stdenv.mkDerivation {
  pname = "flow-desktop";
  inherit version;

  src = fetchurl {
    url = "https://github.com/Flow-Tube/Flow-Desktop/releases/download/v${version}/Flow_${version}_linux_amd64.deb";
    hash = "sha256-jpOcLCR/SLJLlN8QbK/I8M25HNeL+lNjb7r8sLtG8mE=";
  };

  nativeBuildInputs = [
    dpkg
    autoPatchelfHook
    wrapGAppsHook3
  ];

  # What the .deb's `Depends:` names, in nixpkgs' spelling. GStreamer plays the
  # video (gst-libav has the H.264 decoder YouTube needs most), glib-networking
  # gives WebKitGTK TLS.
  buildInputs = [
    gtk3
    webkitgtk_4_1
    libsoup_3
    cairo
    gdk-pixbuf
    glib
    glib-networking
    dbus
    stdenv.cc.cc.lib
  ]
  ++ (with gst_all_1; [
    gstreamer
    gst-plugins-base
    gst-plugins-good
    gst-plugins-bad
    gst-plugins-ugly
    gst-libav
  ]);

  unpackPhase = ''
    runHook preUnpack
    dpkg-deb -x $src .
    runHook postUnpack
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p $out
    cp -r usr/* $out/

    desktop="$out/share/applications/${product}.desktop"
    test -x "$out/bin/${bin}"
    test -f "$out/lib/${product}/sidecar/integrity.cjs"
    test -f "$desktop"

    # Tells Flow that a package manager owns its updates, so the in-app
    # updater stays off (as in the AUR packages): Nix keeps it current.
    touch "$out/lib/${product}/distro-managed"

    # A desktop file name without a space, as KDE and xdg-mime prefer.
    mv "$desktop" "$out/share/applications/${bin}.desktop"
    runHook postInstall
  '';

  # The tray icon (music controls) is loaded at run time, not linked. Node.js
  # runs the fallback for YouTube's bot check; xdg-open opens links outside.
  preFixup = ''
    gappsWrapperArgs+=(
      --prefix LD_LIBRARY_PATH : "${lib.makeLibraryPath [ libayatana-appindicator ]}"
      --prefix PATH : "${lib.makeBinPath [ nodejs xdg-utils ]}"
    )
  '';

  meta = {
    description = "Privacy-first YouTube and YouTube Music client with local recommendations";
    homepage = "https://github.com/Flow-Tube/Flow-Desktop";
    license = lib.licenses.gpl3Only;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    mainProgram = bin;
    platforms = [ "x86_64-linux" ];
  };
}
