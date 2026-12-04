# ClipGrab video downloader, packaged from the official AppImage
# (https://clipgrab.org/download-clipgrab/). nixpkgs removed clipgrab.
# Update: change `version`, set `hash = lib.fakeHash;`, run `rebuild` and copy
# the hash Nix reports into this file.
{ lib, appimageTools, fetchurl }:

let
  pname = "clipgrab";
  version = "3.9.14";

  src = fetchurl {
    url = "https://download.clipgrab.org/ClipGrab-${version}-x86_64.AppImage";
    hash = "sha256-TWoGabPaSZLSLIWtCsgO2QlVRLWKzbvam1XqeV0QZzk=";
  };

  contents = appimageTools.extract { inherit pname version src; };
in
appimageTools.wrapType2 {
  inherit pname version src;

  # The AppImage brings its own libgcrypt but not libgpg-error, which it needs.
  extraPkgs = pkgs: [ pkgs.libgpg-error ];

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
