# Home server's local AI (Gemma 4 E4B on llama.cpp) as an agent in T3 Code, via OpenCode.
#
# The API answers only from the home network and the UniFi VPN, and only with its key
# (`https://ki.anien.me:8443/v1`). The key lives in ~/.config/ki-api-key (mode 0600,
# copied over SSH from the server); OpenCode reads it at runtime, so it never enters Git
# or the Nix store. Without that file the provider simply fails; nothing else changes.
# The server side is documented in the server repo, docs/ki.md.
{ pkgs, username, ... }:

let
  domain = "ki.anien.me";
  opencodeConfig = {
    "$schema" = "https://opencode.ai/config.json";
    autoupdate = false;
    share = "disabled";
    model = "ki/gemma-4-e4b";
    small_model = "ki/gemma-4-e4b";
    provider.ki = {
      npm = "@ai-sdk/openai-compatible";
      name = "Lokale KI";
      options = {
        baseURL = "https://${domain}:8443/v1";
        apiKey = "{file:~/.config/ki-api-key}";
        # llama.cpp answers one request at a time; others wait in its queue.
        timeout = 900000;
      };
      models.gemma-4-e4b = {
        name = "Gemma 4 E4B (lokal)";
        tool_call = true;
        attachment = true;
        limit = {
          context = 32768;
          output = 8192;
        };
      };
    };
  };
in
{
  # Public DNS sends this name to the reverse proxy, which does not pass port 8443 on.
  networking.hosts."192.168.23.10" = [ domain ];

  home-manager.users.${username} = {
    home.packages = [ pkgs.opencode ];
    xdg.configFile."opencode/opencode.json".text = builtins.toJSON opencodeConfig;
  };
}
