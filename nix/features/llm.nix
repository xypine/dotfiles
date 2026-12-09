{ self, inputs, ... }:
{
  flake.nixosModules.llm =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    let
      workspaceDir = "/srv/llm";

      # Runs as `llm` inside the machinectl PAM/logind session so rootless
      # podman gets a proper XDG_RUNTIME_DIR, DBus session, and cgroup v2 subtree.
      llmSessionInit = pkgs.writeShellScript "llm-session-init" ''
        start_dir="''${1:-$HOME}"
        shift || true

        if [ -d "$start_dir" ] && [ -x "$start_dir" ] && [ -r "$start_dir" ]; then
          cd "$start_dir"
        else
          cd "$HOME"
        fi

        if [ "$#" -eq 0 ]; then
          exec ${pkgs.fish}/bin/fish -l
        else
          exec ${pkgs.fish}/bin/fish -l -c 'exec $argv' -- "$@"
        fi
      '';

      # Immutable root-owned wrapper permitted via NOPASSWD sudo for `elias`.
      # Hardcodes the target user (`llm@.host`) and uses `--` so no extra
      # machinectl flags can be injected.
      llmEnter = pkgs.writeShellScriptBin "llm-enter" ''
        set -euo pipefail
        start_dir="''${1:-/home/llm}"
        shift || true

        term="''${TERM:-xterm-256color}"
        if [[ ! "$term" =~ ^[a-zA-Z0-9._+-]+$ ]]; then
          term="xterm-256color"
        fi

        exec /run/current-system/sw/bin/machinectl shell \
          --quiet \
          --setenv="TERM=$term" \
          --setenv="COLORTERM=truecolor" \
          -- llm@.host ${llmSessionInit} "$start_dir" "$@"
      '';

      llmShell = pkgs.writeShellScriptBin "llm-shell" ''
        exec /run/wrappers/bin/sudo ${llmEnter}/bin/llm-enter "$PWD" "$@"
      '';

      podmanPkg = config.virtualisation.podman.package;

      llamaEnabled = config.services.llama-cpp.enable;
      llamaPort = toString (config.services.llama-cpp.settings.port or 8080);
      llamaApiKeyFile = config.services.llama-cpp.settings.api-key-file or null;

      # Wrap `pi` so npm extension installs target a writable prefix and, when
      # local llama.cpp is enabled on this host, preconfigure Pi's built-in
      # `llama.cpp` router provider without putting the API key in the Nix store.
      piWrapped = pkgs.writeShellScriptBin "pi" ''
        set -euo pipefail
        export NPM_CONFIG_PREFIX="''${NPM_CONFIG_PREFIX:-$HOME/.pi/npm}"
        export PATH="$PATH:${lib.makeBinPath [ pkgs.nodejs ]}"
        ${lib.optionalString llamaEnabled ''
          export LLAMA_BASE_URL="''${LLAMA_BASE_URL:-http://127.0.0.1:${llamaPort}}"
          ${lib.optionalString (llamaApiKeyFile != null) ''
            if [ -z "''${LLAMA_API_KEY:-}" ] && [ -r ${lib.escapeShellArg llamaApiKeyFile} ]; then
              export LLAMA_API_KEY="$(${pkgs.coreutils}/bin/head -n 1 ${lib.escapeShellArg llamaApiKeyFile} | ${pkgs.coreutils}/bin/tr -d '\r\n')"
            fi
          ''}
        ''}
        exec ${pkgs.pi-coding-agent}/bin/pi "$@"
      '';

      starshipBase = builtins.fromTOML (builtins.readFile ../home-manager/starship_preset.toml);
    in
    {
      # Dedicated primary group and shared workspace group
      users.groups = {
        llm = { };
        llm-workspace = { };
      };

      # System user (UID < 1000) so it stays hidden from display managers
      # (plasma-login-manager / AccountsService) and cannot log in with a password.
      users.users.llm = {
        isSystemUser = true;
        description = "Isolated user for LLM agents and local inference";
        group = "llm";
        extraGroups = [
          "llm-workspace"
          "render" # GPU compute (/dev/kfd, /dev/dri/renderD*) without webcam (/dev/video*)
        ];
        home = "/home/llm";
        createHome = true;
        homeMode = "700";
        useDefaultShell = true;
        autoSubUidGidRange = true; # Sub-UID/GID ranges for rootless Podman
        linger = true; # Keep user systemd manager & rootless podman.socket alive
      };

      users.users.elias.extraGroups = [ "llm-workspace" ];

      # Shared workspace between `elias` and `llm` with setgid + default POSIX ACL
      # so files created by either user are automatically readable & writable by both.
      systemd.tmpfiles.rules = [
        "d ${workspaceDir} 2770 elias llm-workspace -"
        "a+ ${workspaceDir} - - - - d:g:llm-workspace:rwX,g:llm-workspace:rwX"
      ];

      # Rootless Podman (coexists cleanly with system Docker since dockerCompat
      # and dockerSocket stay disabled; `llm` is not in the `docker` or `podman` groups).
      virtualisation.podman = {
        enable = true;
        defaultNetwork.settings.dns_enabled = true;
      };

      # Run local llama.cpp inference service as `llm` when enabled on a host.
      systemd.services.llama-cpp.serviceConfig = lib.mkIf config.services.llama-cpp.enable {
        DynamicUser = lib.mkForce false;
        User = "llm";
        Group = "llm";
        SupplementaryGroups = [ "render" ];
        PrivateUsers = lib.mkForce false;
      };

      # Expose `llm-shell` helper for `elias`
      environment.systemPackages = [ llmShell ];

      # Allow `elias` to switch to `llm` without a password:
      # 1. `llm-shell` -> full systemd session via `machinectl shell` (for interactive use & rootless podman)
      # 2. `sudo -u llm ...` -> direct non-interactive command execution as `llm`
      security.sudo.extraRules = [
        {
          users = [ "elias" ];
          commands = [
            {
              command = "${llmEnter}/bin/llm-enter";
              options = [ "NOPASSWD" ];
            }
          ];
        }
        {
          users = [ "elias" ];
          runAs = "llm";
          commands = [
            {
              command = "ALL";
              options = [ "NOPASSWD" ];
            }
          ];
        }
      ];

      # Home Manager configuration for `llm`
      home-manager.users.llm =
        { config, ... }:
        {
          home.username = "llm";
          home.homeDirectory = "/home/llm";
          home.stateVersion = "24.05";

          programs.home-manager.enable = true;

          # Headless CLI/agent user: skip Stylix graphical theming targets
          stylix.autoEnable = false;

          home.file."workspace".source = config.lib.file.mkOutOfStoreSymlink workspaceDir;

          home.packages = with pkgs; [
            # CLI & dev utilities
            ripgrep
            jq
            fzf
            tree
            file
            which
            gnused
            gnutar
            gawk
            zip
            unzip
            p7zip
            xz
            zstd
            btop
            lsof
            direnv
            devenv
            nix-output-monitor

            # Data & Python tooling
            sqlite
            duckdb
            python3
            uv

            # LLM CLIs
            antigravity-cli
            piWrapped

            # Rootless container tooling (`docker` shims to rootless `podman`
            # only in `llm`'s profile, leaving `elias`'s Docker untouched)
            podman-compose
            (writeShellScriptBin "docker" ''
              exec ${podmanPkg}/bin/podman "$@"
            '')
          ];

          programs.git = {
            enable = true;
            settings = {
              user = {
                name = "LLM Agent";
                email = "llm@localhost";
              };
              init.defaultBranch = "main";
              safe.directory = "${workspaceDir}/*";
            };
          };

          programs.jujutsu = {
            enable = true;
            settings = {
              user = {
                name = "LLM Agent";
                email = "llm@localhost";
              };
              ui = {
                pager = ":builtin";
              };
            };
          };

          programs.direnv = {
            enable = true;
            nix-direnv.enable = true;
          };

          programs.tmux.enable = true;

          programs.fish = {
            enable = true;
            functions = {
              fish_greeting = "";
              fish_key_bindings = "fish_vi_key_bindings";
            };
            loginShellInit = ''
              fish_add_path -g ~/.local/bin
              set -gx UV_PYTHON_PREFERENCE only-system
              if set -q XDG_RUNTIME_DIR
                set -gx DOCKER_HOST "unix://$XDG_RUNTIME_DIR/podman/podman.sock"
              end
            '';
            interactiveShellInit = ''
              fish_vi_key_bindings
              set -g fish_cursor_default block
              set -g fish_cursor_insert line
              set -g fish_cursor_visual block blink
            '';
          };

          # Distinct purple username badge so `llm` shells stand out visually from `elias`
          programs.starship = {
            enable = true;
            settings = starshipBase // {
              palette = lib.mkForce "gruvbox_dark";
              format = builtins.replaceStrings [ "color_orange" ] [ "color_purple" ] starshipBase.format;
              username = (starshipBase.username or { }) // {
                style_user = "bg:color_purple fg:color_fg0";
                style_root = "bg:color_purple fg:color_fg0";
              };
              hostname = (starshipBase.hostname or { }) // {
                style = "bg:color_purple fg:color_fg0";
              };
            };
          };
        };

      # Give `elias` convenient access to the shared workspace and avoid git dubious-ownership warnings
      home-manager.users.elias =
        { config, ... }:
        {
          programs.git.settings.safe.directory = "${workspaceDir}/*";
          home.file."llm-workspace".source = config.lib.file.mkOutOfStoreSymlink workspaceDir;
        };
    };
}
