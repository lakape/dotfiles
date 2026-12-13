# Antigravity CLI (`agy`), the ACP runtime T3 Code uses for its Antigravity
# provider. T3 Code finds it on PATH, so no per-machine setup is needed.
#
# Google publishes a prebuilt binary only. Update: the `update` command reads
# the current version, URL and sha512 from the manifest below and rewrites
# `version`, `url` and `hash` on its own. By hand: copy them from
#   https://antigravity-cli-auto-updater-974169037036.us-central1.run.app/manifests/linux_amd64.json
# and convert the hash with `nix hash convert --hash-algo sha512 --to sri <hex>`.
{ lib, stdenv, fetchurl, autoPatchelfHook }:

stdenv.mkDerivation rec {
  pname = "antigravity-cli";
  version = "1.5.30";

  src = fetchurl {
    url = "https://storage.googleapis.com/antigravity-public/antigravity-cli/1.5.30-6546581994995712/linux-x64/cli_linux_x64.tar.gz";
    hash = "sha512-3lKllDd3gQBc+W4oc24V+eGYq+xsRzo2ato8lgcnmNN6YyfIr05il+m62l86FBnGhliNhdCaxZo4M1Ul2Z3IaA==";
  };

  sourceRoot = ".";
  nativeBuildInputs = [ autoPatchelfHook ];
  dontStrip = true;

  installPhase = ''
    runHook preInstall
    install -Dm755 antigravity $out/bin/agy
    runHook postInstall
  '';

  meta = {
    description = "Google Antigravity command-line agent (ACP runtime for T3 Code)";
    homepage = "https://antigravity.google";
    license = lib.licenses.unfree;
    mainProgram = "agy";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
