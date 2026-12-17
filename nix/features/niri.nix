{ self, inputs, ... }:
let
  helpers = "~/.config/sway/scripts";

  mkNiri =
    {
      pkgs,
      lib,
      fallbackWallpaper ? null,
    }:
    let
      swayosdClient = lib.getExe' pkgs.swayosd "swayosd-client";

      lockedSpawn = args: _: {
        props.allow-when-locked = true;
        content.spawn = args;
      };

      niriBg = pkgs.writeShellScript "niri-bg" ''
        if [ -f "$HOME/Sync/wp/ferns3.png" ]; then
          exec ${lib.getExe pkgs.swaybg} -m fill -i "$HOME/Sync/wp/ferns3.png"
        ${lib.optionalString (fallbackWallpaper != null) ''
          elif [ -f "${fallbackWallpaper}" ]; then
            exec ${lib.getExe pkgs.swaybg} -m fill -i "${fallbackWallpaper}"
        ''}else
          exec ${lib.getExe pkgs.swaybg} -c "#282828"
        fi
      '';

      niriLock = pkgs.writeShellScript "niri-lock" ''
        if ${lib.getExe' pkgs.procps "pgrep"} -xu "$USER" swaylock >/dev/null; then
          exit 0
        fi
        if [ -f "$HOME/Sync/wp/ferns3_blurred.png" ]; then
          exec ${lib.getExe pkgs.swaylock} -f
        ${lib.optionalString (fallbackWallpaper != null) ''
          elif [ -f "${fallbackWallpaper}" ]; then
            exec ${lib.getExe pkgs.swaylock} -C /dev/null -f -i "${fallbackWallpaper}" -s fill
        ''}else
          exec ${lib.getExe pkgs.swaylock} -C /dev/null -f -c 282828
        fi
      '';

      niriIdle = pkgs.writeShellScript "niri-idle" ''
        exec ${lib.getExe pkgs.swayidle} -w \
          timeout 300 '${niriLock}' \
          timeout 360 '${lib.getExe pkgs.niri} msg action power-off-monitors' \
            resume '${lib.getExe pkgs.niri} msg action power-on-monitors' \
          timeout 60 '${lib.getExe' pkgs.procps "pgrep"} -xu "$USER" swaylock >/dev/null && ${lib.getExe pkgs.niri} msg action power-off-monitors' \
            resume '${lib.getExe' pkgs.procps "pgrep"} -xu "$USER" swaylock >/dev/null && ${lib.getExe pkgs.niri} msg action power-on-monitors' \
          before-sleep '${niriLock}' \
          lock '${niriLock}'
      '';

      niriCwd = pkgs.writeShellScript "niri-cwd" ''
        pid=$(${lib.getExe pkgs.niri} msg -j focused-window 2>/dev/null | ${lib.getExe pkgs.jq} -r '.pid // empty')
        if [ -n "$pid" ]; then
          child=$(${lib.getExe' pkgs.procps "pgrep"} --newest --parent "$pid" 2>/dev/null)
          if [ -n "$child" ] && cwd=$(readlink "/proc/$child/cwd" 2>/dev/null); then
            printf '%s\n' "$cwd"
            exit 0
          fi
        fi
        printf '%s\n' "$HOME"
      '';

      niriPickColor = pkgs.writeShellScript "niri-pick-color" ''
        hex=$(${lib.getExe pkgs.niri} msg pick-color | ${lib.getExe pkgs.gawk} '/^Hex:/ { printf "%s", $2 }')
        if [ -n "$hex" ]; then
          printf '%s' "$hex" | ${lib.getExe' pkgs.wl-clipboard "wl-copy"}
        fi
      '';
    in
    inputs.wrapper-modules.wrappers.niri.wrap {
      inherit pkgs;
      settings = {
        prefer-no-csd = _: { };
        hotkey-overlay.skip-at-startup = _: { };
        screenshot-path = "~/Pictures/Screenshots/Screenshot from %Y-%m-%d %H-%M-%S.png";

        # --- Startup Applications ---
        spawn-at-startup = [
          [ "${niriBg}" ]
          [ (lib.getExe pkgs.waybar) ]
          [ (lib.getExe' pkgs.swayosd "swayosd-server") ]
          [ "${niriIdle}" ]
          [ (lib.getExe pkgs.swaynotificationcenter) ]
          [ "${pkgs.lxqt.lxqt-policykit}/bin/lxqt-policykit-agent" ]
          [
            (lib.getExe' pkgs.wl-clipboard "wl-paste")
            "--type"
            "text"
            "--watch"
            (lib.getExe pkgs.cliphist)
            "store"
          ]
          [
            (lib.getExe' pkgs.wl-clipboard "wl-paste")
            "--type"
            "image"
            "--watch"
            (lib.getExe pkgs.cliphist)
            "store"
          ]
        ];

        xwayland-satellite.path = lib.getExe pkgs.xwayland-satellite;

        layout = {
          gaps = 0;
          always-center-single-column = _: { };

          preset-column-widths = [
            { proportion = 0.33333; }
            { proportion = 0.5; }
            { proportion = 0.66667; }
          ];

          default-column-width = {
            proportion = 0.5;
          };

          focus-ring.off = _: { };

          border = {
            width = 2;
            active-color = "#504945";
            inactive-color = "#282828";
            urgent-color = "#b8bb26";
          };
        };

        input = {
          disable-power-key-handling = _: { };
          warp-mouse-to-focus = _: { };

          touchpad = {
            tap = _: { };
            natural-scroll = _: { };
          };

          keyboard = {
            repeat-delay = 300;
            repeat-rate = 40;
            xkb = {
              layout = "eu,fi";
              variant = ",nodeadkeys";
              options = "caps:swapescape";
            };
          };
        };

        window-rules = [
          {
            matches = [
              { app-id = "(?i)^alacritty$"; }
              { app-id = "^kitty$"; }
            ];
            draw-border-with-background = false;
            background-effect = {
              blur = true;
            };
          }
          {
            matches = [
              { app-id = "^pavucontrol(-qt)?$"; }
              { app-id = "^lxqt-policykit-agent$"; }
              {
                app-id = "firefox$";
                title = "^Picture-in-Picture$";
              }
            ];
            open-floating = true;
          }
        ];

        layer-rules = [
          {
            matches = [
              { namespace = "^rofi$"; }
            ];
            geometry-corner-radius = 10;
            background-effect = {
              blur = true;
              xray = false;
            };
          }
          {
            matches = [
              { namespace = "^swaync-control-center$"; }
              { namespace = "^swaync-notification-window$"; }
              { namespace = "^waybar$"; }
              { namespace = "^swayosd$"; }
            ];
            background-effect = {
              blur = true;
              xray = false;
            };
          }
        ];

        # --- Key Bindings ---
        binds = {
          # Audio / Volume (with OSD)
          "XF86AudioRaiseVolume" = lockedSpawn [
            swayosdClient
            "--output-volume"
            "5"
          ];
          "XF86AudioLowerVolume" = lockedSpawn [
            swayosdClient
            "--output-volume"
            "-5"
          ];
          "XF86AudioMute" = lockedSpawn [
            swayosdClient
            "--output-volume"
            "mute-toggle"
          ];
          "XF86AudioMicMute" = lockedSpawn [
            swayosdClient
            "--input-volume"
            "mute-toggle"
          ];

          # Media Controls (with OSD)
          "XF86AudioPlay" = lockedSpawn [
            swayosdClient
            "--playerctl"
            "play-pause"
          ];
          "XF86AudioPause" = lockedSpawn [
            swayosdClient
            "--playerctl"
            "pause"
          ];
          "XF86AudioStop" = lockedSpawn [
            swayosdClient
            "--playerctl"
            "stop"
          ];
          "XF86AudioNext" = lockedSpawn [
            swayosdClient
            "--playerctl"
            "next"
          ];
          "XF86AudioPrev" = lockedSpawn [
            swayosdClient
            "--playerctl"
            "prev"
          ];

          # Screen Brightness (with OSD)
          "XF86MonBrightnessUp" = lockedSpawn [
            swayosdClient
            "--brightness"
            "+5"
          ];
          "XF86MonBrightnessDown" = lockedSpawn [
            swayosdClient
            "--brightness"
            "-5"
          ];

          # Basics
          "Mod+Shift+Slash".show-hotkey-overlay = _: { };
          "Mod+Return".spawn = [ (lib.getExe pkgs.alacritty) ];
          "Mod+Shift+Q" = _: {
            props.repeat = false;
            content.close-window = _: { };
          };
          # Use `rofi` from PATH so Home Manager's wrapped plugins (calc, emoji) are loaded
          "Mod+D".spawn = [
            "rofi"
            "-terminal"
            (lib.getExe pkgs.alacritty)
            "-show"
            "combi"
          ];
          "Mod+Shift+Escape" = _: {
            props.allow-inhibiting = false;
            content.spawn = [ "${niriLock}" ];
          };
          "Mod+Equal".spawn = [
            (lib.getExe' pkgs.swaynotificationcenter "swaync-client")
            "-t"
          ];

          # Clipboard & Calculator
          "Mod+P".spawn-sh =
            "${helpers}/cliphist-rofi-img | rofi -dmenu -p 'Clipboard' -i | cliphist decode | ifne sh -c 'cat | wl-copy'";
          "Mod+N".spawn-sh =
            "rofi -show calc -modi calc -no-show-match -no-sort -automatic-save-to-history -calc-command 'wl-copy {result}'";

          # Screenshots & Color Picker (Niri-native)
          "Mod+Shift+P".spawn = [ "${niriPickColor}" ];
          "Mod+Shift+S".screenshot = _: { };
          "Print".screenshot = _: { };
          "Ctrl+Print".screenshot-screen = _: { };
          "Alt+Print".screenshot-window = _: { };
          "Mod+X".spawn-sh = "pkill waybar || waybar";

          # Specialized Terminals
          "Mod+Shift+Return".spawn-sh = ''${lib.getExe pkgs.alacritty} --working-directory "$(${niriCwd})"'';
          "Mod+B".spawn-sh = ''${lib.getExe pkgs.kitty} --working-directory "$(${niriCwd})" -e ${lib.getExe pkgs.yazi}'';

          # Overview & Shortcuts Inhibit Escape Hatch
          "Mod+O" = _: {
            props.repeat = false;
            content.toggle-overview = _: { };
          };
          "Mod+Escape" = _: {
            props.allow-inhibiting = false;
            content.toggle-keyboard-shortcuts-inhibit = _: { };
          };

          # Focus (h, j, k, l)
          "Mod+H".focus-column-or-monitor-left = _: { };
          "Mod+J".focus-window-or-monitor-down = _: { };
          "Mod+K".focus-window-or-monitor-up = _: { };
          "Mod+L".focus-column-or-monitor-right = _: { };

          # Move (Shift + h, j, k, l)
          "Mod+Shift+H".consume-or-expel-window-left = _: { };
          "Mod+Shift+J".move-window-down-or-to-workspace-down = _: { };
          "Mod+Shift+K".move-window-up-or-to-workspace-up = _: { };
          "Mod+Shift+L".consume-or-expel-window-right = _: { };
          "Mod+Shift+bracketleft".move-column-left-or-to-monitor-left = _: { };
          "Mod+Shift+bracketright".move-column-right-or-to-monitor-right = _: { };

          # Mouse Wheel Navigation
          "Mod+WheelScrollDown" = _: {
            props.cooldown-ms = 150;
            content.focus-workspace-down = _: { };
          };
          "Mod+WheelScrollUp" = _: {
            props.cooldown-ms = 150;
            content.focus-workspace-up = _: { };
          };
          "Mod+WheelScrollRight".focus-column-right = _: { };
          "Mod+WheelScrollLeft".focus-column-left = _: { };

          # Workspaces
          "Mod+1".focus-workspace = 1;
          "Mod+2".focus-workspace = 2;
          "Mod+3".focus-workspace = 3;
          "Mod+4".focus-workspace = 4;
          "Mod+5".focus-workspace = 5;
          "Mod+6".focus-workspace = 6;
          "Mod+7".focus-workspace = 7;
          "Mod+8".focus-workspace = 8;
          "Mod+9".focus-workspace = 9;
          "Mod+0".focus-workspace = 10;

          # Move to Workspaces
          "Mod+Shift+1".move-column-to-workspace = 1;
          "Mod+Shift+2".move-column-to-workspace = 2;
          "Mod+Shift+3".move-column-to-workspace = 3;
          "Mod+Shift+4".move-column-to-workspace = 4;
          "Mod+Shift+5".move-column-to-workspace = 5;
          "Mod+Shift+6".move-column-to-workspace = 6;
          "Mod+Shift+7".move-column-to-workspace = 7;
          "Mod+Shift+8".move-column-to-workspace = 8;
          "Mod+Shift+9".move-column-to-workspace = 9;
          "Mod+Shift+0".move-column-to-workspace = 10;

          # Layout Manipulation
          "Mod+C".consume-window-into-column = _: { };
          "Mod+V".expel-window-from-column = _: { };
          "Mod+W".toggle-column-tabbed-display = _: { };
          "Mod+R".switch-preset-column-width = _: { };
          "Mod+F".maximize-column = _: { };
          "Mod+Shift+F".fullscreen-window = _: { };
          "Mod+Ctrl+Shift+F".toggle-windowed-fullscreen = _: { };
          "Mod+Shift+Space".toggle-window-floating = _: { };

          # Resizing
          "Mod+Ctrl+H".set-column-width = "-10%";
          "Mod+Ctrl+L".set-column-width = "+10%";
          "Mod+Ctrl+K".set-window-height = "-10%";
          "Mod+Ctrl+J".set-window-height = "+10%";

          # System
          "Mod+Shift+C".do-screen-transition = _: { };
          "Mod+Shift+E".quit = _: { };
        };
      };
    };
in
{
  flake.nixosModules.niri =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    {
      programs.niri = {
        enable = true;
        package = mkNiri {
          inherit pkgs lib;
          fallbackWallpaper = lib.attrByPath [ "stylix" "image" ] null config;
        };
      };

      # Backlight permissions for swayosd-client / brightnessctl (video group)
      services.udev.packages = [ pkgs.swayosd ];

      environment.systemPackages = with pkgs; [
        brightnessctl
        playerctl
        swaybg
        swayidle
        swaylock
        swayosd
        wireplumber # provides wpctl
      ];
    };

  perSystem =
    {
      pkgs,
      lib,
      ...
    }:
    {
      packages.myNiri = mkNiri { inherit pkgs lib; };
    };
}
