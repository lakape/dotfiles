# KDE Connect: phone and tablet talk to the laptop over the home network
# (notifications, clipboard, file sharing, media control, remote input).
#
# The NixOS module installs KDE Connect, starts its daemon at login (the
# package's own autostart entry) and opens TCP and UDP 1714-1764, on which the
# devices find and reach each other. Plasma here has no panel, so the KDE
# Connect applet of Plasma's system tray never shows: the indicator below puts
# KDE Connect into the KOS bar's tray instead. Its own autostart entry is only
# for desktops other than KDE, so Home Manager adds one.
#
# Pairing: install KDE Connect on the phone (F-Droid or Play Store), open it on
# the same network, choose the laptop and accept the request on the laptop
# (tray icon > Pair, or the KDE Connect page in System Settings).
{ config, username, ... }:

let
  kdeconnect = config.programs.kdeconnect.package;
in
{
  programs.kdeconnect.enable = true;

  home-manager.users.${username} = {
    xdg.configFile."autostart/org.kde.kdeconnect.indicator.desktop".text = ''
      [Desktop Entry]
      Type=Application
      Name=KDE Connect Indicator
      Exec=${kdeconnect}/bin/kdeconnect-indicator
      Icon=kdeconnect
      NoDisplay=true
      X-KDE-autostart-phase=2
    '';
  };
}
