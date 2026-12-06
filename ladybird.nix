# Ladybird browser, packaged from the official AppImage.
#
# nixpkgs only has a monthly snapshot (0-unstable-2026-11-01) while ladybird.org
# publishes a numbered release (2026.48.2 on 2026-11-30). The version, the
# download URL and the checksum are not written down here: they all come from
# the release manifest https://download.ladybird.org/releases.json, which is the
# flake input `ladybird-releases` (see flake.nix). `update-flake` (or
# `nix flake update ladybird-releases`) fetches the manifest again, the next
# `rebuild` installs the newest release.
{ lib, appimageTools, fetchurl, releases }:

let
  manifest = builtins.fromJSON (builtins.readFile releases);

  # Newest release first (ISO timestamps sort as text).
  newest = builtins.head (lib.sort (a: b: a.published > b.published) manifest.releases);

  download = lib.findFirst
    (d: d.platform == "Linux" && (d.architecture or "") == "x86_64" && lib.hasSuffix ".AppImage" d.name)
    (throw "ladybird.nix: release ${newest.version} has no Linux x86_64 AppImage in releases.json")
    newest.downloads;

  pname = "ladybird";
  version = newest.version;

  src = fetchurl {
    inherit (download) url;
    sha256 = download.sha256;
  };

  contents = appimageTools.extract { inherit pname version src; };
in
appimageTools.wrapType2 {
  inherit pname version src;

  # The AppImage brings Qt, ffmpeg and ICU along, but not libgpg-error (needed
  # by its libgcrypt) or the graphics and font stack of the host.
  extraPkgs = pkgs: with pkgs; [
    libgpg-error
    libGL
    libxkbcommon
    vulkan-loader
    wayland
  ];

  extraInstallCommands = ''
    install -Dm644 ${contents}/org.ladybird.Ladybird.desktop \
      $out/share/applications/org.ladybird.Ladybird.desktop
    # Point every Exec= line at our wrapper `ladybird`, keeping the arguments.
    # Upstream has shipped both `Exec=Ladybird` and `Exec=ladybird`; a fixed
    # string replacement broke the build when it changed, this does not.
    sed -i -E 's|^(Try)?Exec=[^ ]+|\1Exec=ladybird|' \
      $out/share/applications/org.ladybird.Ladybird.desktop
    grep -q '^Exec=ladybird' $out/share/applications/org.ladybird.Ladybird.desktop
    install -Dm644 ${contents}/org.ladybird.Ladybird.svg \
      $out/share/icons/hicolor/scalable/apps/org.ladybird.Ladybird.svg
  '';

  meta = {
    description = "Independent web browser with a novel engine";
    homepage = "https://ladybird.org";
    license = lib.licenses.bsd2;
    mainProgram = "ladybird";
    platforms = [ "x86_64-linux" ];
  };
}
