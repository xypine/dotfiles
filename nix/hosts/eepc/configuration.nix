{ self, inputs, ... }:
{

  flake.nixosModules.eepcConfiguration =
    {
      pkgs,
      lib,
      config,
      ...
    }:
    let
      # Secret-safe Home Assistant MCP wrapper pointing at the Tailscale `homeassistant` node.
      # Reads the Long-Lived Access Token at runtime from /var/lib/llama-cpp/ha-token (0640 llm:llm-workspace).
      haMcpPython = pkgs.python3.withPackages (ps: [ ps.ha-mcp ]);
      haMcpWrapper = pkgs.writeShellScriptBin "ha-mcp-wrapper" ''
        set -euo pipefail
        token_file="/var/lib/llama-cpp/ha-token"
        if [ ! -r "$token_file" ]; then
          echo "ha-mcp-wrapper: missing or unreadable $token_file" >&2
          exit 1
        fi
        export HOMEASSISTANT_URL="http://homeassistant.collie-tone.ts.net:8123"
        export HOMEASSISTANT_TOKEN="$(${pkgs.coreutils}/bin/tr -d '\r\n' < "$token_file")"
        export ENABLE_TOOL_SEARCH=true
        export PYTHONPATH="${haMcpPython}/${pkgs.python3.sitePackages}''${PYTHONPATH:+:$PYTHONPATH}"
        exec ${haMcpPython}/bin/ha-mcp "$@"
      '';

      mcpServersJson = builtins.toJSON {
        mcpServers = {
          homeassistant = {
            command = "${haMcpWrapper}/bin/ha-mcp-wrapper";
          };
        };
      };

      llamaMcpConfig = pkgs.writeText "llama-mcp.json" mcpServersJson;
    in
    {
      # Enable flakes
      nix.settings.experimental-features = [
        "nix-command"
        "flakes"
      ];
      # Allow proprietary packages
      nixpkgs.config.allowUnfree = true;

      networking.hostName = "eepc";
      imports = [
        self.nixosModules.base
        self.nixosModules.home
        self.nixosModules.llm
        self.nixosModules.graphical
        self.nixosModules.eepcHardware
        self.nixosModules.kde
        # self.nixosModules.niri
        # self.nixosModules.cosmic
        self.nixosModules.gamescope
      ];

      boot = {
        # Fancy boot animation
        plymouth = {
          enable = false;
          # theme = "rings";
          # themePackages = with pkgs; [
          #   # By default we would install all themes
          #   (adi1090x-plymouth-themes.override {
          #     selected_themes = [ "rings" ];
          #   })
          # ];
        };

        # Enable "Silent Boot"
        consoleLogLevel = 0;
        kernelParams = [
          "quiet"
          "splash"
          "boot.shell_on_fail"
          "loglevel=3"
          "rd.systemd.show_status=false"
          "rd.udev.log_level=3"
          "udev.log_priority=3"
        ];
        # Hide the OS choice for bootloaders.
        # It's still possible to open the bootloader list by pressing any key
        # It will just not appear on screen unless a key is pressed
        loader.timeout = 0;

        extraModulePackages = with config.boot.kernelPackages; [
          # Virtual camera
          v4l2loopback
          # Backlight control for external displays
          ddcci-driver
        ];
        kernelModules = [
          "v4l2loopback"
          #
          "i2c-dev"
          "ddcci_backlight"
        ];
      };

      services.logind.settings.Login = {
        HandlePowerKey = "sleep";
        HandlePowerKeyLongPress = "poweroff";
        HandleHibrenateKey = "sleep";
        # allow hibernation or hybrid sleep
        SleepOperation = "suspend-then-hibernate hybrid-sleep suspend hibernate";
      };

      # Enable networking
      networking.networkmanager.enable = true; # Easiest to use and most distros use this by default.
      hardware.bluetooth.enable = true; # enables support for Bluetooth
      hardware.bluetooth.powerOnBoot = true; # powers up the default Bluetooth controller on boot
      hardware.bluetooth.settings = {
        General = {
          ControllerMode = "dual";
          FastConnectable = true;
        };
      };
      #services.blueman.enable = true;

      hardware.xpadneo.enable = true;

      # Media server
      services.jellyfin.enable = true;

      # For steam
      hardware.graphics.enable32Bit = true;
      services.pulseaudio.support32Bit = true;

      # Misc packages
      environment.systemPackages = with pkgs; [
        mesa
        mesa.drivers
        eden

        nvtopPackages.amd
        bitwig-studio
        prismlauncher
        openrgb-with-all-plugins
        r2modman

        ultrastardx
      ];

      # Backlight control for external displays
      hardware.i2c.enable = true;

      # Factorio server
      # services.factorio = {
      #   enable = true;
      # };
      # Minecraft
      # services.minecraft-server = {
      #   enable = true;
      #   eula = true; # set to true if you agree to Mojang's EULA: https://account.mojang.com/documents/minecraft_eula
      #   declarative = true;
      #
      #   # see here for more info: https://minecraft.gamepedia.com/Server.properties#server.properties
      #   serverProperties = {
      #     server-port = 25565;
      #     gamemode = "survival";
      #     motd = " # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #";
      #     max-players = 20;
      #     enable-rcon = false;
      #     # This password can be used to administer your minecraft server.
      #     # Exact details as to how will be explained later. If you want
      #     # you can replace this with another password.
      #     "rcon.password" = "2nicegamebro1";
      #     level-seed = "10292992";
      #   };
      # };

      # Local LLM backend
      services.llama-cpp =
        let
          llamaPresets = pkgs.writeText "llama-presets.ini" ''
            version = 1

            [*]
            device = ROCm0
            parallel = 2
            flash-attn = on
            cache-type-k = q8_0
            cache-type-v = q8_0
            cache-reuse = 256
            spec-type = ngram-mod

            [Inkling-2-Mini-UD-IQ3_XXS]
            spec-type = draft-dspark
            spec-draft-model = /mnt/fast/llama/.drafts/dspark-Inkling-2-Mini-Q8_0.gguf
            spec-draft-n-max = 3
            fit-target = 2560

            [Inkling-2-Mini-UD-IQ4_XS]
            spec-type = draft-dspark
            spec-draft-model = /mnt/fast/llama/.drafts/dspark-Inkling-2-Mini-Q8_0.gguf
            spec-draft-n-max = 3
            fit-target = 2560

            [Qwen4-35B-A3B-UD-IQ3_XXS]
            spec-type = draft-dflash2
            spec-draft-model = /mnt/fast/llama/.drafts/dflash-Qwen4-35B-A3B-Q8_0.gguf
            spec-draft-n-max = 7
            fit-target = 2560

            [Ternary-Bonsai-2.5-27B-Q2_0]
            mmproj = /mnt/fast/llama/Ternary-Bonsai-2.5-27B-Q2_0/Ternary-Bonsai-2.5-27B-mmproj-BF16.gguf
            spec-type = draft-mtp

            [bge-m3-Q8_0]
            embeddings = true
            cache-type-k = f16
            cache-type-v = f16
            spec-type = none
          '';
        in
        {
          enable = true;
          settings = {
            host = "0.0.0.0";
            port = 1331;
            models-dir = "/mnt/fast/llama";
            models-preset = "${llamaPresets}";
            models-memory-margin = 1024;
            sleep-idle-seconds = 900;
            metrics = true;
            api-key-file = "/var/lib/llama-cpp/api-keys.txt";
            mcp-servers-config = "${llamaMcpConfig}";
          };
          # Build both Vulkan (RADV) and ROCm (gfx1101 + all FA quants) into one
          # binary so switching backends is a 1-line `device = Vulkan0|ROCm0` toggle.
          package =
            (inputs.llama-cpp.packages.${pkgs.stdenv.hostPlatform.system}.rocm.override {
              rocmGpuTargets = "gfx1101"; # RX 7800 XT (Navi 32)
              useVulkan = true;
            }).overrideAttrs
              (old: {
                cmakeFlags = (old.cmakeFlags or [ ]) ++ [
                  (lib.cmakeBool "GGML_CUDA_FA_ALL_QUANTS" true)
                ];
              });
        };
      systemd.tmpfiles.rules = [
        "d /var/lib/llama-cpp 2750 llm llm-workspace -"
        "z /var/lib/llama-cpp 2750 llm llm-workspace -"
      ];
      systemd.services.llama-cpp = {
        environment.VK_DRIVER_FILES =
          "/run/opengl-driver/share/vulkan/icd.d/radeon_icd.x86_64.json";
        preStart = ''
          if [ ! -s /var/lib/llama-cpp/api-keys.txt ]; then
            umask 027
            ${pkgs.openssl}/bin/openssl rand -hex 24 > /var/lib/llama-cpp/api-keys.txt
          fi
        '';
        # Allow Python/C-extension JIT/trampolines used by stdio MCP servers like ha-mcp
        # and keep /var/lib/llama-cpp group-owned by llm-workspace so `elias` can read tokens/keys.
        serviceConfig = {
          Group = lib.mkForce "llm-workspace";
          MemoryDenyWriteExecute = lib.mkForce false;
        };
      };
      home-manager.users.elias.home.file.".gemini/config/mcp_config.json" = {
        force = true;
        text = mcpServersJson;
      };
      home-manager.users.llm.home.file.".gemini/config/mcp_config.json" = {
        force = true;
        text = mcpServersJson;
      };

      # # Snapcast client listening to pc
      # systemd.user.services.snapclient-local = {
      #   wantedBy = [
      #     "default.target"
      #   ];
      #   after = [
      #     "pipewire.service"
      #     "pipewire-pulse.service"
      #   ];
      #   serviceConfig = {
      #     ExecStartPre = "${pkgs.coreutils}/bin/sleep 5"; # Add a 5-second delay before starting snapclient
      #     ExecStart = "${pkgs.snapcast}/bin/snapclient -h 127.0.0.1 --player pulse -s alsa_output.pci-0000_00_1f.3.analog-stereo";
      #   };
      # };
      # Snapcast client listening to homeassistant
      systemd.user.services.snapclient-ha = {
        unitConfig.ConditionUser = "elias";
        wantedBy = [
          "default.target"
        ];
        after = [
          "pipewire.service"
          "pipewire-pulse.service"
        ];
        serviceConfig = {
          ExecStartPre = "${pkgs.coreutils}/bin/sleep 10"; # Add a 5-second delay before starting snapclient
          ExecStart = "${pkgs.snapcast}/bin/snapclient -h homeassistant --player pulse -s alsa_output.pci-0000_00_1f.3.analog-stereo";
          Restart = "always";

        };
      };

      # OpenRGB
      services.hardware.openrgb = {
        enable = true;
        package = pkgs.openrgb-with-all-plugins;
      };

      # TUI Git server
      services.soft-serve = {
        enable = true;
        settings = {
          name = "EEPC";
          ssh = {
            listen_addr = ":23231";
            public_url = "ssh://eepc:23231";
          };
          http = {
            listen_addr = ":23232";
            public_url = "http://eepc:23232";
          };
          stats.listen_addr = ":23233";
          initial_admin_keys = [
            "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFPPdANVtEU5YNoQepD3c1ymriPUeOXgkZUMgcNYYMUR git@eliaseskelinen.fi"
          ];
        };
      };
      services.rkvm = {
        enable = true;
      };
      # Syncthing
      systemd.services.syncthing.environment.STNODEFAULTFOLDER = "true";
      services.syncthing = {
        enable = true;
        user = "elias";
        dataDir = "/home/elias/";
        configDir = "/home/elias/.config/syncthing";
        key = "/home/elias/.keys/eepc/key.pem";
        cert = "/home/elias/.keys/eepc/cert.pem";
        overrideDevices = true; # overrides any devices added or deleted through the WebUI
        guiAddress = "0.0.0.0:8384";
        settings = {
          options = {
            gui = {
              user = "elias";
            };
          };
          devices = {
            "framework" = {
              id = "LZ4PBSZ-6AQOTSE-LKR4H5X-EURURFD-BGBMWXW-KJMCODJ-Y4WUZDI-YWFIOQE";
              autoAcceptFolders = true;
            };
            "compaq" = {
              id = "CK6VPIN-ZC6WWSO-HQZXFKH-DRSJCSV-WC750VZ-JKRAHJE-WOO63G2-TSP4AQ7";
              autoAcceptFolders = true;
            };
            "snote" = {
              id = "QAWFVL3-FPKO7II-HBBAUEZ-SFTRJXW-ONUGZOB-XD37KL3-AA6UEXT-CO2KUQJ";
              autoAcceptFolders = true;
            };
            "yoga" = {
              id = "2X2MYK6-NIVMB4E-ISRV53P-C2XCKIJ-UZBP6JG-C7GCU3P-4MLKTKP-W3V7TQO";
              autoAcceptFolders = true;
            };
            "op9" = {
              id = "QHBG3X6-IINRX47-T2XSLHC-G5HZRZV-ZSQQSOS-KQOWOQP-PLJLTAQ-HEBS2QO";
              autoAcceptFolders = true;
            };
            # "device1" = { id = "DEVICE-ID-GOES-HERE"; };
            # "device2" = { id = "DEVICE-ID-GOES-HERE"; };
          };
          folders = {
            "Sync" = {
              # Name of folder in Syncthing, also the folder ID
              path = "/home/elias/Sync"; # Which folder to add to Syncthing
              devices = [
                "yoga"
                "op9"
              ];
              id = "fi.ruta.default-11";
            };
            "SNOTE Document" = {
              path = "/home/elias/SNOTE/Document";
              devices = [
                "snote"
                "op9"
                "yoga"
                "framework"
              ];
              id = "f1pck-thru9";
            };
            "SNOTE Export" = {
              path = "/home/elias/SNOTE/Export";
              devices = [
                "snote"
                "op9"
                "yoga"
                "framework"
              ];
              id = "eeyb3-mgteg";
            };
            "SNOTE Note" = {
              path = "/home/elias/SNOTE/Note";
              devices = [
                "snote"
                "op9"
                "yoga"
                "framework"
              ];
              id = "xl1sw-jjhif";
            };
            "SNOTE WP" = {
              path = "/home/elias/SNOTE/WP";
              devices = [
                "snote"
                "op9"
                "yoga"
                "compaq"
                "framework"
              ];
              id = "7b60c-guusr";
            };
          };
        };
      };

      networking.hosts = {
        "0.0.0.0" = [
          "paradise-s1.battleye.com"
          "test-s1.battleye.com"
          "paradiseenhanced-s1.battleye.com"
        ];
      };

      # Open ports in the firewall.
      # networking.firewall.allowedTCPPorts = [ ... ];
      # networking.firewall.allowedUDPPorts = [ ... ];
      # Or disable the firewall altogether.
      networking.firewall.enable = false;
    };
}
