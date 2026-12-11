# ClipGrab video downloader, packaged from the official AppImage
# (https://clipgrab.org/download-clipgrab/). nixpkgs removed clipgrab.
#
# ClipGrab downloads videos with yt-dlp, which it would fetch from GitHub
# itself. That download fails ("SSL handshake failed"): the AppImage's Qt 5.12
# needs OpenSSL 1.1, which nixpkgs removed as end of life. So ClipGrab gets
# yt-dlp from nixpkgs instead, kept current by `update-flake`.
#
# Update: change `version`, set `hash = lib.fakeHash;`, run `rebuild` and copy
# the hash Nix reports into this file.
{ lib, appimageTools, fetchurl, writeScriptBin, yt-dlp }:

let
  pname = "clipgrab";
  version = "3.9.14";

  src = fetchurl {
    url = "https://download.clipgrab.org/ClipGrab-${version}-x86_64.AppImage";
    hash = "sha256-TWoGabPaSZLSLIWtCsgO2QlVRLWKzbvam1XqeV0QZzk=";
  };

  contents = appimageTools.extract { inherit pname version src; };

  # ClipGrab runs yt-dlp as `python3 <path to yt-dlp>`, but nixpkgs' yt-dlp is
  # a shell wrapper, so a Python script stands in for it on the PATH.
  yt-dlp-shim = writeScriptBin "yt-dlp" ''
    #!/usr/bin/env python3
    import os, sys
    os.execv("${lib.getExe yt-dlp}", ["yt-dlp"] + sys.argv[1:])
  '';
in
appimageTools.wrapType2 {
  inherit pname version src;

  # The AppImage brings its own libgcrypt but not libgpg-error, which it needs.
  # python3 runs the yt-dlp shim, ffmpeg converts downloads (e.g. to MP3).
  extraPkgs = pkgs: [
    pkgs.libgpg-error
    pkgs.python3
    pkgs.ffmpeg
    yt-dlp-shim
  ];

  # ClipGrab prefers its own yt-dlp in ~/.local/share/ClipGrab/ClipGrab. A
  # failed download leaves an empty file there, which `python3` runs without
  # error, so ClipGrab would take it as working. Remove it.
  profile = ''
    own_yt_dlp="''${XDG_DATA_HOME:-$HOME/.local/share}/ClipGrab/ClipGrab/yt-dlp"
    [ -e "$own_yt_dlp" ] && [ ! -s "$own_yt_dlp" ] && rm -f "$own_yt_dlp"
  '';

  # The desktop file already says `Exec=clipgrab`, the name of the wrapper.
  # The AppImage keeps its icon outside the `apps/` folder of the theme.
  extraInstallCommands = ''
    install -Dm644 ${contents}/clipgrab.desktop $out/share/applications/clipgrab.desktop
    install -Dm644 ${contents}/clipgrab.png $out/share/icons/hicolor/64x64/apps/clipgrab.png
  '';

  meta = {
    description = "Downloader and converter for online videos";
    homepage = "https://clipgrab.org";
    license = lib.licenses.gpl3Plus;
    mainProgram = "clipgrab";
    platforms = [ "x86_64-linux" ];
  };
}
