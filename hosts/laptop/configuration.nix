{ config, lib, pkgs, ... }:

let
  # Each service's own address, http://<name>.laptop.local, and the port on
  # the laptop that nginx passes it on to. The addresses with a port, such as
  # http://laptop.local:2283, keep working too.
  webApps = {
    immich = 2283;
    jellyfin = 8096;
    navidrome = 4533;
    paperless = 28981;
    jobops = 3001;
    resume = 3002; # Reactive Resume
    coder = 3000;
    openwebui = 8081;
    homeassistant = 8123;
    music = 8095; # Music Assistant
    rmfakecloud = 3004; # Immich's machine learning has 3003
  };
  webAppHosts = map (name: "${name}.laptop.local") (lib.attrNames webApps);
  # Nibomo (further down) answers at five names of its own, over HTTPS only:
  # https://app.nibomo.laptop.local is the one to open.
  nibomoDomain = "nibomo.laptop.local";
  nibomoHosts = map (name: "${name}.${nibomoDomain}") [
    "app"
    "api"
    "auth"
    "mcp"
    "media"
  ];
  # The mailbox on the laptop that Nibomo's sign-in codes go to, also HTTPS.
  nibomoMailHost = "mail.${nibomoDomain}";
  # An nginx location that passes requests on to Nibomo's gateway (further
  # down) as requests for one of its names.
  nibomoGateway = name: {
    proxyPass = "https://127.0.0.1:8443";
    proxyWebsockets = true;
    # Sends the gateway's name in place of the one the browser used; the
    # gateway sets the X-Forwarded headers itself.
    recommendedProxySettings = false;
    extraConfig = ''
      proxy_set_header Host ${name};
      proxy_request_buffering off;
      # Chat answers stream in as they're written.
      proxy_buffering off;
      # The gateway picks the service by the name, and checks the name in
      # the connection matches the one in the request.
      proxy_ssl_server_name on;
      proxy_ssl_name ${name};
      # The gateway offers browsers HTTP/3 (QUIC, over UDP 443), which nginx
      # doesn't speak and the firewall doesn't let in. Safari takes the offer
      # and its calls to the API then fail ("Load failed", "The API is
      # unavailable"). nginx drops the offer and tells browsers to forget one
      # they kept.
      proxy_hide_header Alt-Svc;
      add_header Alt-Svc clear always;
    '';
  };
  # Every name the laptop announces on the Wi-Fi besides laptop.local.
  localNames = webAppHosts ++ nibomoHosts ++ [ nibomoMailHost ];
  # rmapi for rmfakecloud (further down) instead of reMarkable's cloud. It
  # keeps its sign-in in a file of its own, so `rmapi` stays signed in to
  # reMarkable's cloud.
  rmapiFakecloud = pkgs.writeShellScriptBin "rmapi-fakecloud" ''
    mkdir -p "$HOME/.config/rmapi"
    export RMAPI_HOST=http://127.0.0.1:3004
    export RMAPI_CONFIG="$HOME/.config/rmapi/rmfakecloud.conf"
    exec ${pkgs.rmapi}/bin/rmapi "$@"
  '';
  # A Gree air conditioner that drops off the Wi-Fi is usually back within a
  # few minutes. Bob hands it this script, which waits up to 15 minutes, then
  # sends the command and says out loud how it went. There is one copy per
  # room (`klimatyzacja_ponow_<area>`, mode restart), so a newer command for
  # that room replaces the one still waiting.
  acRetryScript = {
    alias = "Klimatyzacja: ponów, gdy klimatyzator wróci";
    mode = "restart";
    sequence = [
      {
        wait_template = "{{ has_value(entity) }}";
        timeout = "00:15:00";
        continue_on_timeout = true;
      }
      {
        variables = {
          room_label = "{{ (area_name(entity) or state_attr(entity, 'friendly_name') or entity) | lower }}";
          temp_num = "{{ temperature | default(0) | float(0) }}";
          mode_pl = "{{ {'fan_only': 'nawiew', 'cool': 'chłodzenie', 'heat': 'grzanie', 'dry': 'osuszanie', 'auto': 'tryb automatyczny'}.get(hvac, hvac) }}";
        };
      }
      {
        variables.what = "{{ mode_pl }}{{ ' na ' ~ (temp_num | int) ~ (' stopnie' if ((temp_num | int) % 10 in [2, 3, 4] and (temp_num | int) % 100 not in [12, 13, 14]) else ' stopni') if (temp_num >= 16 and temp_num <= 30 and hvac in ['cool', 'heat', 'auto', 'dry']) else '' }}";
      }
      {
        "if" = [
          {
            condition = "template";
            value_template = "{{ has_value(entity) }}";
          }
        ];
        "then" = [
          # Gree units need a moment after reconnecting before they take orders.
          { delay.seconds = 5; }
          {
            action = "climate.set_hvac_mode";
            continue_on_error = true;
            target.entity_id = "{{ entity }}";
            data.hvac_mode = "{{ hvac }}";
          }
          {
            "if" = [
              {
                condition = "template";
                value_template = "{{ temp_num >= 16 and temp_num <= 30 and hvac in ['auto', 'cool', 'heat', 'dry'] }}";
              }
            ];
            "then" = [
              {
                action = "climate.set_temperature";
                continue_on_error = true;
                target.entity_id = "{{ entity }}";
                data.temperature = "{{ temp_num }}";
              }
            ];
          }
          {
            "if" = [
              {
                condition = "template";
                value_template = "{{ (fan | default('')) | length > 0 and hvac != 'off' }}";
              }
            ];
            "then" = [
              {
                action = "climate.set_fan_mode";
                continue_on_error = true;
                target.entity_id = "{{ entity }}";
                data.fan_mode = "{{ fan }}";
              }
            ];
          }
          {
            wait_template = "{{ is_state(entity, hvac) }}";
            timeout = "00:00:20";
            continue_on_timeout = true;
          }
          {
            action = "assist_satellite.announce";
            continue_on_error = true;
            target.entity_id = "assist_satellite.laptop";
            data = {
              preannounce = false;
              message = "{% if is_state(entity, hvac) %}Klimatyzator ({{ room_label }}) wrócił do sieci, {{ 'wyłączyłem go' if hvac == 'off' else 'włączyłem ' ~ what }}.{% else %}Klimatyzator ({{ room_label }}) wrócił do sieci, ale nie przyjął polecenia.{% endif %}";
            };
          }
        ];
        "else" = [
          {
            action = "assist_satellite.announce";
            continue_on_error = true;
            target.entity_id = "assist_satellite.laptop";
            data = {
              preannounce = false;
              message = "Klimatyzator ({{ room_label }}) przez kwadrans nie wrócił do Wi-Fi, więc nie udało się go przełączyć.";
            };
          }
        ];
      }
    ];
  };
in
{
  imports = [
    ./hardware-configuration.nix
  ]
  # Disk-encryption settings the installer wrote, if any (see scripts/bootstrap.sh).
  ++ lib.optional (builtins.pathExists ./installer-extras.nix) ./installer-extras.nix;

  # Pushing to main on GitHub updates this laptop within about 5 minutes.
  services.nixos-git-deploy = {
    enable = true;
    repo = "pawel-li/nixos-config";
  };

  boot.loader.systemd-boot.enable = true;
  boot.loader.systemd-boot.configurationLimit = 10;
  boot.loader.efi.canTouchEfiVariables = true;

  networking.hostName = "laptop";
  networking.networkmanager.enable = true;

  time.timeZone = "Europe/Warsaw";
  i18n.defaultLocale = "en_US.UTF-8";
  services.xserver.xkb.layout = "pl";
  console.keyMap = "pl2";

  services.displayManager.gdm.enable = true;
  services.desktopManager.gnome.enable = true;

  services.pulseaudio.enable = false;
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
  };

  hardware.bluetooth.enable = true;
  hardware.enableRedistributableFirmware = true;
  services.fwupd.enable = true;
  services.printing.enable = true;

  # Stays on around the clock so the services below are always reachable:
  # closing the lid does nothing, and nothing can suspend or hibernate it.
  # The screen still turns off when idle.
  services.logind.settings.Login.HandleLidSwitch = "ignore";
  systemd.sleep.settings.Sleep = {
    AllowSuspend = "no";
    AllowHibernation = "no";
    AllowHybridSleep = "no";
    AllowSuspendThenHibernate = "no";
  };
  # GNOME's idle timers, at the login screen and in your session, so it never
  # tries (or offers) to suspend. The power button asks what to do.
  services.displayManager.gdm.autoSuspend = false;
  programs.dconf.profiles.user.databases = [
    {
      settings."org/gnome/settings-daemon/plugins/power" = {
        sleep-inactive-ac-type = "nothing";
        sleep-inactive-battery-type = "nothing";
        power-button-action = "interactive";
      };
    }
  ];
  # In a power cut it keeps going on battery, then shuts down cleanly when the
  # battery is nearly empty (the default, hybrid sleep, is switched off above).
  services.upower.criticalPowerAction = "PowerOff";

  # Compressed in-RAM swap safety net for the 15 GiB laptop running Immich,
  # Paperless, Jellyfin, Home Assistant, Whisper, Docker/Nibomo, and Ollama
  # without touching the SSD.
  zramSwap.enable = true;

  nixpkgs.config.allowUnfree = true;

  users.users.pawel = {
    isNormalUser = true;
    description = "Pawel";
    # audio + linger keep pawel's PipeWire session running from boot even when
    # nobody is logged into GNOME, so the local voice assistant always has the
    # laptop's microphone and speakers and mixes cleanly with GNOME audio.
    extraGroups = [ "wheel" "networkmanager" "audio" ];
    linger = true;
    # The Mac's key, for `ssh pawel@laptop.local` from the home Wi-Fi.
    openssh.authorizedKeys.keys = [ "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKT/YvGZUHfZjFXX7XjTvKw17BVJBb1jLWcuwEvl1lym" ];
  };

  # SSH with a key only, no passwords. Its port is open on Wi-Fi alone (see the
  # firewall below), so openFirewall, which would open it everywhere, stays off.
  services.openssh = {
    enable = true;
    openFirewall = false;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
      AllowUsers = [ "pawel" ];
    };
  };

  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 14d";
  };
  nix.optimise.automatic = true;

  # Services here are for the home Wi-Fi: each one listens on every address,
  # and the firewall lets them answer only devices on the Wi-Fi network the
  # laptop is on, over IPv4 (the ports below). Nothing else gets through: not
  # the internet, not a network cable, not Docker containers (except Coder's,
  # further down). Other devices reach the services at laptop.local, which
  # avahi announces on the network. It announces only the IPv4 address, so
  # devices don't try the blocked IPv6 one first. nssmdns4 lets the laptop
  # itself use .local names too, so the same links work everywhere.
  services.avahi = {
    nssmdns4 = true;
    ipv6 = false;
    publish = {
      enable = true;
      addresses = true;
    };
  };
  networking.firewall.extraCommands =
    let
      wifiTcpPorts = [
        22 # SSH, with a key only
        80 # Glance, and every <name>.laptop.local, through nginx
        443 # Nibomo, through nginx (HTTPS)
        8080 # Glance
        2283 # Immich
        8096 # Jellyfin
        4533 # Navidrome
        28981 # Paperless
        3001 # JobOps
        3002 # Reactive Resume
        3000 # Coder
        8081 # Open WebUI
        8123 # Home Assistant
        8095 # Music Assistant web UI
        8097 # Music Assistant audio stream server
        8927 # Music Assistant Sendspin
        7000 # Music Assistant AirPlay
        1704 # Snapcast audio stream (Music Assistant)
        1780 # Snapcast web/HTTP RPC (Music Assistant)
        3004 # rmfakecloud
      ];
      wifiUdpPorts = [
        1900 # Jellyfin, for TVs and players that look for media servers
        7359 # Jellyfin, for its apps to find it
        987 # PlayStation 4 discovery / Home Assistant ps4 integration
        1987 # PlayStation 4 Second Screen pairing (Home Assistant ps4 integration)
      ];
      # iptables' multiport module takes at most 15 ports per rule.
      chunkPorts =
        ports:
        if ports == [ ] then
          [ ]
        else
          [ (lib.take 15 ports) ] ++ chunkPorts (lib.drop 15 ports);
      multiportRules =
        proto: ports:
        lib.concatMapStringsSep "\n" (
          chunk:
          "iptables -w -A nixos-fw -i wl+ -p ${proto} -m multiport --dports ${lib.concatMapStringsSep "," toString chunk} -j nixos-fw-accept"
        ) (chunkPorts ports);
    in
    # wl+ is any Wi-Fi interface. A service's openFirewall = true would open
    # its port on every network instead, so the services here leave it off.
    # docker0 is Docker's network: Coder's workspaces reach Coder (through
    # nginx on 80, or directly on 3000 for ones built before it moved to
    # coder.laptop.local) and its DNS server (53) through it. br-nibomo is
    # the network Nibomo's containers reach the internet on; they look up
    # names on the internet through that same DNS server. UDP 443 (HTTP/3)
    # is turned away at once instead of ignored, so a browser that still
    # remembers Nibomo's old HTTP/3 offer (see nginx below) goes back to
    # HTTPS over TCP straight away rather than waiting for it to time out.
    ''
      ${multiportRules "tcp" wifiTcpPorts}
      ${multiportRules "udp" wifiUdpPorts}
      # Gree AC discovery broadcasts to 255.255.255.255:7000; conntrack does not
      # match unicast replies from source port 7000 to a broadcast packet.
      iptables -w -A nixos-fw -i wl+ -p udp --sport 7000 -j nixos-fw-accept
      # Music Assistant AirPlay (UDP), Snapcast streams, and librespot Spotify
      # Connect pairing (TCP) use ephemeral ports on the home Wi-Fi.
      iptables -w -A nixos-fw -i wl+ -p udp --dport 32768:65535 -j nixos-fw-accept
      iptables -w -A nixos-fw -i wl+ -p tcp --dport 32768:65535 -j nixos-fw-accept
      iptables -w -A nixos-fw -i wl+ -p udp --dport 443 -j REJECT
      iptables -w -A nixos-fw -i docker0 -p tcp -m multiport --dports 53,80,3000 -j nixos-fw-accept
      iptables -w -A nixos-fw -i docker0 -p udp --dport 53 -j nixos-fw-accept
      iptables -w -A nixos-fw -i br-nibomo -p tcp --dport 53 -j nixos-fw-accept
      iptables -w -A nixos-fw -i br-nibomo -p udp --dport 53 -j nixos-fw-accept
    '';

  # Glance: the start page, at http://laptop.local (nginx below passes port 80
  # on to it) and http://laptop.local:8080. Links to every service below and
  # shows whether each one is up.
  services.glance = {
    enable = true;
    settings = {
      server.host = "[::]"; # every address, IPv4 and IPv6
      pages = [
        {
          name = "Home";
          columns = [
            {
              size = "small";
              widgets = [
                { type = "calendar"; }
                { type = "server-stats"; }
              ];
            }
            {
              size = "full";
              widgets = [
                {
                  type = "monitor";
                  title = "Services";
                  cache = "1m";
                  # url is the link; check-url is what Glance itself polls.
                  sites = [
                    {
                      title = "Immich";
                      url = "http://immich.laptop.local";
                      check-url = "http://127.0.0.1:2283/api/server/ping";
                      icon = "di:immich";
                    }
                    {
                      title = "Jellyfin";
                      url = "http://jellyfin.laptop.local";
                      check-url = "http://127.0.0.1:8096/health";
                      icon = "di:jellyfin";
                    }
                    {
                      title = "Navidrome";
                      url = "http://navidrome.laptop.local";
                      check-url = "http://127.0.0.1:4533/app/";
                      icon = "di:navidrome";
                    }
                    {
                      title = "Paperless";
                      url = "http://paperless.laptop.local";
                      check-url = "http://127.0.0.1:28981/accounts/login/";
                      icon = "di:paperless-ngx";
                    }
                    {
                      title = "JobOps";
                      url = "http://jobops.laptop.local";
                      check-url = "http://127.0.0.1:3001/health";
                      icon = "mdi:briefcase-search";
                    }
                    {
                      title = "Reactive Resume";
                      url = "http://resume.laptop.local";
                      check-url = "http://127.0.0.1:3002/api/health";
                      icon = "di:reactive-resume";
                    }
                    {
                      title = "Coder";
                      url = "http://coder.laptop.local";
                      check-url = "http://127.0.0.1:3000/healthz";
                      icon = "di:coder";
                    }
                    {
                      title = "Open WebUI";
                      url = "http://openwebui.laptop.local";
                      check-url = "http://127.0.0.1:8081/health";
                      icon = "di:open-webui";
                    }
                    {
                      title = "Home Assistant";
                      url = "http://homeassistant.laptop.local";
                      check-url = "http://127.0.0.1:8123/manifest.json";
                      icon = "di:home-assistant";
                    }
                    {
                      title = "Music Assistant";
                      url = "http://music.laptop.local";
                      check-url = "http://127.0.0.1:8095/";
                      icon = "di:music-assistant";
                    }
                    {
                      title = "rmfakecloud";
                      url = "http://rmfakecloud.laptop.local";
                      check-url = "http://127.0.0.1:3004/health";
                      icon = "di:remarkable.png";
                    }
                    {
                      title = "Nibomo";
                      url = "https://app.${nibomoDomain}";
                      check-url = "https://api.${nibomoDomain}/v1/health";
                      # The laptop's own certificate authority (below)
                      # isn't one Glance knows.
                      allow-insecure = true;
                      icon = "mdi:cards-outline";
                    }
                  ];
                }
              ];
            }
          ];
        }
      ];
    };
  };

  # Makes http://laptop.local/ show Glance, and http://<name>.laptop.local each
  # service in webApps at the top. Glance also answers when the laptop is
  # opened by its IP address or any other name. Nibomo's names answer over
  # HTTPS, with the certificate from the laptop's certificate authority below.
  services.nginx = {
    enable = true;
    recommendedProxySettings = true;
    # Big uploads (videos, scans) and slow answers (AI models on the
    # processor) need more than nginx's usual 10 MB and 60 seconds.
    clientMaxBodySize = "0"; # no limit
    proxyTimeout = "600s";
    virtualHosts = {
      glance = {
        default = true;
        locations."/".proxyPass =
          "http://127.0.0.1:${toString config.services.glance.settings.server.port}";
        # The laptop's certificate authority, for devices to install.
        locations."= /laptop-ca.crt" = {
          alias = "/var/lib/laptop-ca/ca.crt";
          extraConfig = "default_type application/x-x509-ca-cert;";
        };
      };
    }
    # http:// on these names redirects to https://. nginx passes them on to
    # Nibomo's own gateway, which sorts them out between its services.
    //
    lib.genAttrs nibomoHosts (name: {
      forceSSL = true;
      sslCertificate = "/var/lib/laptop-ca/server.crt";
      sslCertificateKey = "/var/lib/laptop-ca/server.key";
      locations = {
        "/" = nibomoGateway name;
      }
      # The web app reaches the API and the sign-in service at its own
      # address (see the Nibomo service below), so on app.nibomo.laptop.local
      # these paths go to them. Safari counts every .local name as a site of
      # its own: it refuses the app's calls to api. and auth. as cross-site
      # and keeps cookies from them. The iPhone app still uses api. and auth.
      // lib.optionalAttrs (name == "app.${nibomoDomain}") (
        { "/v1/" = nibomoGateway "api.${nibomoDomain}"; }
        // lib.genAttrs [
          "/api/"
          "= /login"
          "= /logout"
          "= /logout-local"
          "= /browser-hints"
        ] (_: nibomoGateway "auth.${nibomoDomain}")
      );
    })
    // {
      # The mailbox Nibomo's sign-in codes go to (Mailpit, below).
      ${nibomoMailHost} = {
        forceSSL = true;
        sslCertificate = "/var/lib/laptop-ca/server.crt";
        sslCertificateKey = "/var/lib/laptop-ca/server.key";
        locations."/" = {
          proxyPass = "http://127.0.0.1:8025";
          proxyWebsockets = true; # new mail shows up without a reload
        };
      };
    }
    // lib.mapAttrs' (
      name: port:
      lib.nameValuePair "${name}.laptop.local" {
        locations."/" = {
          proxyPass = "http://127.0.0.1:${toString port}";
          proxyWebsockets = true;
          # Passes uploads straight on instead of saving them to disk first.
          extraConfig = "proxy_request_buffering off;";
        };
      }
    ) webApps;
  };

  # Announces the names in webApps and Nibomo's on the Wi-Fi next to
  # laptop.local, at the laptop's current Wi-Fi address: avahi announces only
  # the laptop's own name by itself. Checks the address every 30 seconds and
  # announces again when it changes or a name dropped out.
  services.avahi.publish.userServices = true; # lets this service announce them
  systemd.services.mdns-names = {
    description = "Announce the services' .local names on the Wi-Fi";
    wantedBy = [ "multi-user.target" ];
    requires = [ "avahi-daemon.service" ];
    after = [ "avahi-daemon.service" ];
    path = [
      pkgs.avahi
      pkgs.iproute2
      pkgs.gawk
    ];
    serviceConfig = {
      DynamicUser = true;
      Restart = "always";
    };
    script = ''
      pids=()
      published=""
      announcing() {
        [ ''${#pids[@]} -gt 0 ] || return 1
        for pid in "''${pids[@]}"; do kill -0 "$pid" 2>/dev/null || return 1; done
      }
      while true; do
        address=$(ip -4 -o addr show scope global | awk '$2 ~ /^wl/ { sub("/.*", "", $4); print $4; exit }')
        if [ "$address" != "$published" ] || ! announcing; then
          [ ''${#pids[@]} -eq 0 ] || kill "''${pids[@]}" 2>/dev/null || true
          wait || true
          pids=()
          published=""
          if [ -n "$address" ]; then
            for name in ${lib.concatStringsSep " " localNames}; do
              avahi-publish --address --no-reverse "$name" "$address" &
              pids+=($!)
            done
            published=$address
          fi
        fi
        sleep 30
      done
    '';
  };
  # Programs that look names up without avahi (Coder, and the Docker
  # containers on the laptop's network, which get a copy of /etc/hosts) find
  # the laptop's names here.
  networking.hosts."127.0.0.2" = lib.mkAfter ([ "laptop.local" ] ++ localNames);

  # Immich: photos and videos, http://immich.laptop.local. The first visit asks
  # you to create the admin account; then install the Immich app on your phone
  # to back its photos up here (they're kept in /var/lib/immich). To include
  # the photos already in ~/Pictures, add /home/pawel/Pictures under
  # Administration → External Libraries. Immich sees that folder read-only and
  # nothing else in your home folder. (Immich itself comes from NixOS unstable
  # for now; see flake.nix.)
  services.immich = {
    enable = true;
    host = "::"; # every address, IPv4 and IPv6
  };
  systemd.services.immich-server.serviceConfig = {
    ProtectHome = lib.mkForce "tmpfs";
    BindReadOnlyPaths = [ "/home/pawel/Pictures" ];
  };

  # Jellyfin: films, series and music, http://jellyfin.laptop.local. The first
  # visit walks you through creating the admin account and adding ~/Videos and
  # ~/Music as libraries. Like Navidrome below, it runs as pawel and sees only
  # those two folders, read-only.
  services.jellyfin = {
    enable = true;
    user = "pawel";
    group = "users";
  };
  systemd.services.jellyfin.serviceConfig = {
    ProtectHome = "tmpfs";
    BindReadOnlyPaths = [
      "/home/pawel/Videos"
      "/home/pawel/Music"
    ];
  };
  # Creates ~/Videos and ~/Pictures if they're missing, so Jellyfin and Immich
  # can start. (Navidrome's module does the same for ~/Music.)
  systemd.tmpfiles.settings.mediaFolders =
    lib.genAttrs [ "/home/pawel/Videos" "/home/pawel/Pictures" ] (_: {
      d = {
        mode = ":755";
        user = ":pawel";
        group = ":users";
      };
    });

  # Paperless-ngx: scanned documents and PDFs, searchable, at
  # http://paperless.laptop.local. Create your login once with
  # `sudo paperless-manage createsuperuser`, then drop files onto the page.
  services.paperless = {
    enable = true;
    address = "::"; # every address, IPv4 and IPv6
    # Read Polish and English. This goes in a file and not in `settings`:
    # setting the language there makes NixOS rebuild Paperless with only those
    # languages, which the laptop would compile itself after every nixpkgs
    # update. The standard build already has them all.
    environmentFile = pkgs.writeText "paperless-env" ''
      PAPERLESS_OCR_LANGUAGE=pol+eng
    '';
  };

  # Navidrome music server. Put music in ~/Music, then open
  # http://navidrome.laptop.local; the first visit asks you to create the admin
  # account. It runs as pawel so it can read whatever you copy there, and it
  # sees only that folder, read-only.
  services.navidrome = {
    enable = true;
    user = "pawel";
    group = "users";
    settings = {
      MusicFolder = "/home/pawel/Music";
      Address = "[::]"; # every address, IPv4 and IPv6
    };
  };
  # The module hides all of /home from Navidrome. "tmpfs" hides it too, but lets
  # the ~/Music folder above show through.
  systemd.services.navidrome.serviceConfig.ProtectHome = lib.mkForce "tmpfs";

  # JobOps: job search and applications, http://jobops.laptop.local. It searches
  # job boards, scores each offer against your CV, writes a CV for the ones you
  # pick and tracks where you applied. The first visit asks you to create your
  # account. It isn't packaged for NixOS, so it runs in Docker from the
  # project's own image and keeps its data in /var/lib/job-ops. Settings that
  # can't be made on the page, such as Gmail access, go in /var/lib/job-ops/env
  # (see the README). It uses the laptop's network directly, so the Wi-Fi-only
  # firewall rules apply to it: a port published the usual Docker way would
  # get past them.
  virtualisation.docker = {
    enable = true;
    autoPrune.enable = true; # weekly, clears out images replaced by updates
  };
  virtualisation.oci-containers = {
    backend = "docker";
    containers.job-ops = {
      image = "ghcr.io/dakheera47/job-ops:latest";
      networks = [ "host" ];
      volumes = [
        "/var/lib/job-ops/data:/app/data"
        "/var/lib/job-ops/codex-home:/app/codex-home"
        "/var/lib/job-ops/tectonic-cache:/root/.cache/Tectonic"
      ];
      environmentFiles = [ "/var/lib/job-ops/env" ];
      # Its CVs can go into Reactive Resume, below.
      environment.RXRESUME_URL = "http://resume.laptop.local";
    };
  };
  systemd.tmpfiles.settings.job-ops = {
    "/var/lib/job-ops".d.mode = "0700";
    "/var/lib/job-ops/env".f.mode = "0600";
  };

  # Reactive Resume: a resume builder, at http://resume.laptop.local. The first
  # visit asks you to create your account; then JobOps can write its CVs into
  # it (see the README). Like JobOps it runs in Docker on the laptop's network.
  # Its database is in the laptop's PostgreSQL, uploads go in
  # /var/lib/reactive-resume/data, and the secrets it needs in
  # /var/lib/reactive-resume/env, which the laptop writes itself the first
  # time, so they never end up in this repo.
  virtualisation.oci-containers.containers.reactive-resume = {
    image = "ghcr.io/reactive-resume/reactive-resume:v6"; # the newest 6.x
    networks = [ "host" ];
    environment = {
      PORT = "3002"; # Coder has 3000
      APP_URL = "http://resume.laptop.local"; # signing in works only at this address
    };
    volumes = [ "/var/lib/reactive-resume/data:/app/data" ];
    environmentFiles = [ "/var/lib/reactive-resume/env" ];
  };
  systemd.tmpfiles.settings.reactive-resume = {
    "/var/lib/reactive-resume".d.mode = "0700";
    # The app runs as uid 1000 inside the container.
    "/var/lib/reactive-resume/data".d = {
      mode = "0700";
      user = "1000";
      group = "1000";
    };
  };
  services.postgresql = {
    ensureDatabases = [ "reactive_resume" ];
    ensureUsers = [
      {
        name = "reactive_resume";
        ensureDBOwnership = true;
      }
    ];
  };
  # Writes the secrets the first time and gives the database user the password
  # from them: the container reaches PostgreSQL at 127.0.0.1, which asks for
  # one.
  systemd.services.reactive-resume-setup = {
    description = "Set up Reactive Resume's secrets and database password";
    requiredBy = [ "docker-reactive-resume.service" ];
    before = [ "docker-reactive-resume.service" ];
    requires = [ "postgresql.target" ];
    after = [ "postgresql.target" ];
    path = [
      config.services.postgresql.package
      pkgs.openssl
      pkgs.util-linux
    ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      env=/var/lib/reactive-resume/env
      if [ ! -s $env ]; then
        umask 077
        printf '%s\n' \
          "DATABASE_URL=postgresql://reactive_resume:$(openssl rand -hex 32)@127.0.0.1:5432/reactive_resume" \
          "AUTH_SECRET=$(openssl rand -hex 32)" \
          "ENCRYPTION_SECRET=$(openssl rand -hex 32)" > $env
      fi
      password=$(sed -n 's|^DATABASE_URL=postgresql://reactive_resume:\([^@]*\)@.*|\1|p' $env)
      echo "ALTER ROLE reactive_resume PASSWORD '$password'" |
        runuser -u postgres -- psql -v ON_ERROR_STOP=1 -q
    '';
  };

  # Moves each container to the newest release its image tag points to, once a
  # week. A container restarts only when its image changed.
  systemd.services.container-updates = {
    description = "Update the Docker containers to their latest releases";
    startAt = "weekly";
    path = [ config.virtualisation.docker.package ];
    serviceConfig.Type = "oneshot";
    script = ''
      update() {
        old=$(docker image inspect --format '{{.Id}}' "$1" || true)
        docker pull --quiet "$1" || return 1
        if [ "$(docker image inspect --format '{{.Id}}' "$1")" != "$old" ]; then
          systemctl restart "$2"
        fi
      }
      failed=0
    ''
    + lib.concatMapStrings (c: ''
      update ${c.image} ${c.serviceName}.service || failed=1
    '') (lib.attrValues config.virtualisation.oci-containers.containers)
    + ''
      exit $failed
    '';
  };

  # Coder: development machines ("workspaces") that you or an AI agent on the
  # home Wi-Fi start on demand, at http://coder.laptop.local. The first visit
  # asks you to create the admin account. Its Docker template runs workspaces
  # in containers here on the laptop. Its cloud templates won't work: machines
  # in the cloud can't reach Coder on the home network.
  services.coder = {
    enable = true;
    listenAddress = "[::]:3000"; # every address, IPv4 and IPv6
    # Where devices and workspaces reach Coder. Without it, Coder would open a
    # tunnel from a public address on the internet.
    accessUrl = "http://coder.laptop.local";
    # Coder's newest release (nixpkgs has an older one), with HashiCorp's own
    # build of the Terraform version it expects. Without one bundled, Coder
    # downloads Terraform itself, and 2.28 crashed doing so: its copy of
    # HashiCorp's signing key had expired. nixpkgs' Terraform isn't an option
    # either: its licence isn't free, so NixOS doesn't prebuild it and the
    # laptop would compile it. To update, change a version and set its hash to
    # "": the failed build prints the right one. Coder's
    # provisioner/terraform/install.go names the Terraform it wants.
    package =
      let
        terraform = pkgs.runCommand "terraform-1.16.7" {
          src = pkgs.fetchurl {
            url = "https://releases.hashicorp.com/terraform/1.16.7/terraform_1.16.7_linux_amd64.zip";
            hash = "sha256-VFTvz3/IfwwhExEbmlxxgvDKHG8PI6HhEKUHcKj+Rzs=";
          };
          nativeBuildInputs = [ pkgs.unzip ];
        } "unzip $src terraform && install -D terraform $out/bin/terraform";
      in
      (pkgs.coder.override { inherit terraform; }).overrideAttrs (final: prev: {
        version = "2.38.3";
        src = pkgs.fetchurl {
          url = "https://github.com/coder/coder/releases/download/v${final.version}/coder_${final.version}_linux_amd64.tar.gz";
          hash = "sha256-vwS2Qot2vgdqb+3ASdpGshydqsq7ZMLVmrXXDiw78dU=";
        };
      });
  };
  # Its module doesn't wait for the database it sets up.
  systemd.services.coder = {
    requires = [ "postgresql.target" ];
    after = [ "postgresql.target" ];
  };
  # Lets Coder's Docker template run workspaces on the laptop.
  users.users.coder.extraGroups = [ "docker" ];
  # Workspace containers can't use avahi either. Docker points them at this
  # small DNS server, which answers laptop.local with the laptop's address on
  # Docker's network and passes every other name on to the laptop's own DNS
  # servers. The firewall rules at the top let workspaces reach it and Coder.
  # Nibomo's containers (further down) ask it too, from their own network,
  # br-nibomo.
  virtualisation.docker.daemon.settings = {
    bip = "172.17.0.1/16"; # Docker's usual network, pinned for the line below
    dns = [ "172.17.0.1" ];
  };
  services.dnsmasq = {
    enable = true;
    resolveLocalQueries = false; # the laptop itself keeps its DNS as it is
    settings = {
      interface = [
        "docker0"
        "br-nibomo"
      ];
      bind-dynamic = true; # docker0 and br-nibomo come up after dnsmasq starts
      no-hosts = true; # /etc/hosts says 127.0.0.2, which is right only for the laptop
      address = "/laptop.local/172.17.0.1";
    };
  };

  # reMarkable: drop a PDF or EPUB into ~/reMarkable and it shows up on the
  # tablet a moment later, through reMarkable's free cloud sync (no Connect
  # subscription needed). Sent files move to ~/reMarkable/Sent. Sign in once
  # first: run `rmapi` in a terminal and enter the code from
  # https://my.remarkable.com/device/browser/connect. Once the tablet syncs
  # with rmfakecloud below instead, sign in there with `rmapi-fakecloud` and
  # files go to rmfakecloud from then on.
  systemd.services.remarkable-upload = {
    description = "Send files dropped into ~/reMarkable to the reMarkable tablet";
    wantedBy = [ "multi-user.target" ];
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    path = [
      pkgs.rmapi
      rmapiFakecloud
      pkgs.inotify-tools
    ];
    serviceConfig = {
      User = "pawel";
      Restart = "always";
      RestartSec = 30;
    };
    script = ''
      shopt -s nullglob nocaseglob
      cd /home/pawel/reMarkable
      upload() {
        send=rmapi
        if [ -s "$HOME/.config/rmapi/rmfakecloud.conf" ]; then
          send=rmapi-fakecloud
        fi
        for f in *.pdf *.epub; do
          # Skips empty files: browsers create one before the download lands.
          if [ -s "$f" ] && $send -ni put "./$f" /; then
            mv -- "$f" Sent/
          fi
        done
      }
      # Uploads whenever a file finishes copying or is moved in, and every hour
      # to retry files that didn't go through (say, before rmapi was signed
      # in). Events that come in during an upload wait in the pipe; once a
      # second goes by without one, a single upload covers them all.
      inotifywait --monitor --quiet --event close_write --event moved_to --format x . | {
        upload
        while read -r -t 3600 _ || [ $? -gt 128 ]; do
          while read -r -t 1 _; do :; done
          upload
        done
      }
    '';
  };
  systemd.tmpfiles.settings.remarkable =
    lib.genAttrs [ "/home/pawel/reMarkable" "/home/pawel/reMarkable/Sent" ] (_: {
      d = {
        mode = ":755";
        user = ":pawel";
        group = ":users";
      };
    });

  # rmfakecloud: the reMarkable tablet's cloud, here on the laptop instead of
  # on reMarkable's servers, at http://rmfakecloud.laptop.local. The first
  # sign-in on the page creates the admin account with whatever username and
  # password you type. The tablet needs a small proxy installed over SSH to
  # sync here (see the README), and then syncs only on the home Wi-Fi. Its
  # files and accounts live in /var/lib/rmfakecloud.
  services.rmfakecloud = {
    enable = true;
    port = 3004; # Coder has 3000, Immich's machine learning 3003
    # Where the tablet finds it: the proxy on the tablet answers at this
    # address and passes everything on to the laptop. Newer tablet software
    # takes only https without a port here.
    storageUrl = "https://local.appspot.com";
  };

  # Open WebUI: a chat page for AI models, at http://openwebui.laptop.local. The
  # first visit asks you to create the admin account; anyone who signs up
  # after you waits for your approval. It runs models here on the laptop
  # through Ollama below, and online ones (OpenAI, OpenRouter, ...) once you
  # add their API key under Admin Panel → Settings → Connections. It runs in
  # Docker from the project's own image like JobOps: nixpkgs' licence check
  # counts Open WebUI as not free, so NixOS doesn't prebuild it and the laptop
  # would compile it after every update. Its data is in /var/lib/open-webui.
  virtualisation.oci-containers.containers.open-webui = {
    image = "ghcr.io/open-webui/open-webui:main"; # its newest release
    networks = [ "host" ];
    environment = {
      PORT = "8081"; # Glance has 8080
      WEBUI_URL = "http://openwebui.laptop.local";
      OLLAMA_BASE_URL = "http://127.0.0.1:11434";
      # Keeps the sign-in key with the data, so a restart doesn't sign you out.
      WEBUI_SECRET_KEY_FILE = "/app/backend/data/.webui_secret_key";
      SCARF_NO_ANALYTICS = "True";
      DO_NOT_TRACK = "True";
      ANONYMIZED_TELEMETRY = "False";
    };
    volumes = [ "/var/lib/open-webui:/app/backend/data" ];
  };
  # Ollama runs AI models on the laptop, for Open WebUI and for JobOps (at
  # http://localhost:11434). It answers only the laptop itself. Download
  # models in Open WebUI under Admin Panel → Settings → Models. With no
  # graphics card to use, it runs them on the processor, so small models
  # (3-8B) work best.
  services.ollama = {
    enable = true;
    environmentVariables = {
      OLLAMA_KEEP_ALIVE = "5m";
      OLLAMA_MAX_LOADED_MODELS = "1";
    };
  };

  # Home Assistant: smart home, at http://homeassistant.laptop.local. The
  # first visit walks you through creating your account. Devices it finds on
  # the Wi-Fi show up under Settings → Devices & services. This is Home
  # Assistant on its own, without the Supervisor, so there are no add-ons.
  # An integration whose Python packages aren't installed asks for them in
  # its error message: add its name to extraComponents.
  #
  # The Ecovacs Deebot vacuum (Zgredek) cleans single rooms, the whole home, or
  # the whole home with exclusions — vacuum+mop by default, vacuum-only when
  # "bez mopowania" is requested. Polish voice commands are handled by Google
  # Gemini (`gemini-3.5-flash-lite`, set in the UI) calling the scripts below in parallel (with
  # local Ollama available as a fallback).
  services.home-assistant = {
    enable = true;
    extraPackages =
      python3Packages: with python3Packages; [
        # Hardware-accelerated HTTP/WebSocket compression (silences HA HTTP warning)
        zlib-ng
        isal
      ];
    extraComponents = [
      # what the first-run setup sets up
      "default_config"
      "met"
      "esphome"
      "radio_browser"
      "google_translate"
      "shopping_list"
      # Router SSDP/UPnP discovery flow dependency (`getmac`)
      "upnp"
      # Ecovacs Deebot robot vacuums, through Ecovacs' cloud
      "ecovacs"
      # Gree split air conditioners (local UDP port 7000)
      "gree"
      # Lets AI chats outside Home Assistant (Open WebUI) control the home
      "mcp_server"
      # Local voice assistant (Whisper STT, Piper TTS, laptop microphone satellite)
      "wyoming"
      # Local LLM conversation agent (fallback) and Google Gemini cloud agent
      "ollama"
      "google_generative_ai_conversation"
      # Spotify / Music Assistant playback control
      "spotify"
      "music_assistant"
      # Philips OLED Android TV + PlayStation 4 control
      "philips_js"
      "androidtv_remote"
      "cast"
      "ps4"
    ];
    config = {
      default_config = { };
      homeassistant.internal_url = "http://homeassistant.laptop.local";
      # HTTP reverse-proxy settings (use_x_forwarded_for, trusted_proxies) were
      # migrated to the Home Assistant UI under Settings -> System -> Network.
      # Where automations, scenes and scripts made on the page are saved.
      "automation ui" = "!include automations.yaml";
      "scene ui" = "!include scenes.yaml";
      "script ui" = "!include scripts.yaml";
      # Declarative voice-assistant scripts (loaded alongside UI scripts above).
      # Expose `sprzataj_dom`, `anuluj_zaplanowane_sprzatanie`,
      # `steruj_klimatyzacja`, `anuluj_zaplanowana_klimatyzacje`,
      # `odtworz_spotify`, `steruj_muzyka`, and `zatrzymaj_muzyke` to Assist so
      # Gemini can call them in compound or delayed commands.
      "script nix" = {
        sprzataj_dom_wykonaj = {
          alias = "Sprzątaj dom (wykonanie)";
          mode = "restart";
          sequence = [
            {
              "if" = [
                {
                  condition = "template";
                  value_template = "{{ delay_minutes | default(0) | int(0) > 0 }}";
                }
              ];
              "then" = [
                {
                  delay.minutes = "{{ delay_minutes | int(0) }}";
                }
              ];
            }
            {
              variables = {
                all_rooms = [
                  "moj_pokoj"
                  "kuchnia"
                  "lazienka"
                  "salon"
                  "przedpokoj"
                  "sypialnia"
                ];
                segment_map = {
                  moj_pokoj = [ "5" ];
                  kuchnia = [ "3" ];
                  lazienka = [ "1" ];
                  salon = [ "6" ];
                  przedpokoj = [
                    "2"
                    "0"
                  ];
                  sypialnia = [ "4" ];
                };
                room_map = {
                  moj_pokoj = "moj_pokoj";
                  "mój pokój" = "moj_pokoj";
                  "moj pokoj" = "moj_pokoj";
                  "moim pokoju" = "moj_pokoj";
                  "mojego pokoju" = "moj_pokoj";
                  biuro = "moj_pokoj";
                  biurze = "moj_pokoj";
                  biura = "moj_pokoj";
                  kuchnia = "kuchnia";
                  kuchni = "kuchnia";
                  "kuchnię" = "kuchnia";
                  kuchnie = "kuchnia";
                  lazienka = "lazienka";
                  "łazienka" = "lazienka";
                  "łazience" = "lazienka";
                  "łazienkę" = "lazienka";
                  "łazienki" = "lazienka";
                  lazience = "lazienka";
                  lazienke = "lazienka";
                  salon = "salon";
                  salonie = "salon";
                  salonu = "salon";
                  przedpokoj = "przedpokoj";
                  "przedpokój" = "przedpokoj";
                  przedpokoju = "przedpokoj";
                  korytarz = "przedpokoj";
                  korytarzu = "przedpokoj";
                  hol = "przedpokoj";
                  holu = "przedpokoj";
                  sypialnia = "sypialnia";
                  sypialni = "sypialnia";
                  "sypialnię" = "sypialnia";
                  sypialnie = "sypialnia";
                  "pokój kota" = "sypialnia";
                  "pokoju kota" = "sypialnia";
                  "pokoj kota" = "sypialnia";
                };
                use_vac_only = "{{ without_mop | default(false) | bool(false) }}";
              };
            }
            {
              variables = {
                included_ids = ''
                  {% set raw = rooms if (rooms is iterable and rooms is not string) else (rooms | default("") | string).split(",") %}
                  {% set ns = namespace(ids=[]) %}
                  {% for item in raw %}
                    {% set key = item | string | trim | lower | regex_replace("^(w|we|na|do)\\s+", "") | trim %}
                    {% if key in room_map and room_map[key] not in ns.ids %}
                      {% set ns.ids = ns.ids + [room_map[key]] %}
                    {% elif key in all_rooms and key not in ns.ids %}
                      {% set ns.ids = ns.ids + [key] %}
                    {% endif %}
                  {% endfor %}
                  {{ ns.ids }}
                '';
                excluded_ids = ''
                  {% set raw = exclude_rooms if (exclude_rooms is iterable and exclude_rooms is not string) else (exclude_rooms | default("") | string).split(",") %}
                  {% set ns = namespace(ids=[]) %}
                  {% for item in raw %}
                    {% set key = item | string | trim | lower | regex_replace("^(w|we|na|do|bez|oprócz|oprocz)\\s+", "") | trim %}
                    {% if key in room_map and room_map[key] not in ns.ids %}
                      {% set ns.ids = ns.ids + [room_map[key]] %}
                    {% elif key in all_rooms and key not in ns.ids %}
                      {% set ns.ids = ns.ids + [key] %}
                    {% endif %}
                  {% endfor %}
                  {{ ns.ids }}
                '';
              };
            }
            {
              variables = {
                clean_whole_home = "{{ (included_ids | length == 0) and (excluded_ids | length == 0) }}";
                target_areas = "{{ (included_ids if (included_ids | length > 0) else all_rooms) | reject('in', excluded_ids) | list }}";
              };
            }
            {
              variables = {
                target_segments = ''
                  {% set ns = namespace(segs=[]) %}
                  {% for area in target_areas %}
                    {% for seg in segment_map.get(area, []) %}
                      {% if seg not in ns.segs %}
                        {% set ns.segs = ns.segs + [seg] %}
                      {% endif %}
                    {% endfor %}
                  {% endfor %}
                  {{ ns.segs }}
                '';
              };
            }
            {
              variables = {
                started = false;
                room_names = {
                  moj_pokoj = "mój pokój";
                  kuchnia = "kuchnia";
                  lazienka = "łazienka";
                  salon = "salon";
                  przedpokoj = "przedpokój";
                  sypialnia = "sypialnia";
                };
              };
            }
            {
              variables.where = ''
                {% if clean_whole_home %}cały dom{% else %}{% set ns = namespace(n=[]) %}{% for a in target_areas %}{% set ns.n = ns.n + [room_names.get(a, a)] %}{% endfor %}{{ ns.n | join(', ') }}{% endif %}
              '';
            }
            {
              # Zgredek drops off Ecovacs' cloud for several minutes at a time,
              # even while it sits in the dock with good Wi-Fi. Home Assistant
              # then shows it as unavailable and silently skips every action
              # aimed at it, or the cloud answers errno 500 ("no response").
              # So wait until it is back, send the job, and check that it set
              # off: the station washes the mop first (station state
              # washing_mop, about a minute after the order) and then the vacuum
              # reports cleaning. Up to three tries, then say so out loud.
              repeat = {
                sequence = [
                  {
                    "if" = [
                      {
                        condition = "template";
                        value_template = "{{ repeat.index > 1 }}";
                      }
                    ];
                    # Gives deebot-client's once-a-minute check time to mark a
                    # silent robot unavailable, so the wait below waits for it.
                    "then" = [ { delay.seconds = 75; } ];
                  }
                  {
                    wait_template = "{{ states('vacuum.zgredek') not in ['unavailable', 'unknown'] }}";
                    timeout = "00:08:00";
                    continue_on_timeout = true;
                  }
                  {
                    "if" = [
                      {
                        condition = "template";
                        value_template = "{{ states('vacuum.zgredek') not in ['unavailable', 'unknown'] }}";
                      }
                    ];
                    "then" = [
                      {
                        action = "select.select_option";
                        continue_on_error = true;
                        target.entity_id = "select.zgredek_work_mode";
                        data.option = "{{ 'vacuum' if use_vac_only else 'vacuum_and_mop' }}";
                      }
                      {
                        delay.seconds = 1;
                      }
                      {
                        "if" = [
                          {
                            condition = "template";
                            value_template = "{{ clean_whole_home }}";
                          }
                        ];
                        "then" = [
                          {
                            action = "vacuum.start";
                            continue_on_error = true;
                            target.entity_id = "vacuum.zgredek";
                          }
                        ];
                        "else" = [
                          {
                            "if" = [
                              {
                                condition = "template";
                                value_template = "{{ target_segments | length > 0 }}";
                              }
                            ];
                            "then" = [
                              {
                                # DEEBOT T80 OMNI rejects HA's vacuum.clean_area (spotArea)
                                # with code 20011 ("unknown type"); clean_V2 + freeClean works.
                                action = "vacuum.send_command";
                                continue_on_error = true;
                                target.entity_id = "vacuum.zgredek";
                                data = {
                                  command = "clean_V2";
                                  params = {
                                    act = "start";
                                    content = {
                                      type = "freeClean";
                                      value = "1,{{ target_segments | join(',') }}";
                                    };
                                  };
                                };
                              }
                            ];
                          }
                        ];
                      }
                      {
                        wait_template = "{{ is_state('vacuum.zgredek', 'cleaning') or is_state('sensor.zgredek_station_state', 'washing_mop') }}";
                        timeout = "00:02:30";
                        continue_on_timeout = true;
                      }
                      {
                        variables.started = "{{ is_state('vacuum.zgredek', 'cleaning') or is_state('sensor.zgredek_station_state', 'washing_mop') }}";
                      }
                    ];
                  }
                ];
                "until" = [
                  {
                    condition = "template";
                    value_template = "{{ started or repeat.index >= 3 }}";
                  }
                ];
              };
            }
            {
              "if" = [
                {
                  condition = "template";
                  value_template = "{{ not started }}";
                }
              ];
              "then" = [
                {
                  action = "persistent_notification.create";
                  data = {
                    notification_id = "zgredek_nie_ruszyl";
                    title = "Zgredek nie ruszył";
                    message = "Trzy próby wysłania Zgredka ({{ where | trim }}) nie powiodły się: robot nie odpowiadał chmurze Ecovacs (stan: {{ states('vacuum.zgredek') }}). Sprawdź go w aplikacji Ecovacs.";
                  };
                }
                {
                  action = "assist_satellite.announce";
                  continue_on_error = true;
                  target.entity_id = "assist_satellite.laptop";
                  data = {
                    message = "Zgredek nie odpowiada. Nie udało mi się zacząć sprzątania: {{ where | trim }}.";
                    preannounce = false;
                  };
                }
              ];
            }
          ];
        };
        sprzataj_dom = {
          alias = "Sprzątaj dom";
          description = "Wysyła odkurzacz Zgredek do sprzątania wybranych pokoi lub całego domu, opcjonalnie z wykluczeniem pokoi, bez mopowania albo z opóźnieniem w minutach (np. 'za 20 minut w kuchni' to rooms=kuchnia, delay_minutes=20). Domyślnie Zgredek odkurza i mopuje (without_mop=false); ustaw without_mop=true TYLKO jeśli użytkownik wyraźnie powie bez mopowania lub samo odkurzanie. Dostępne pokoje: moj_pokoj (Mój pokój/Biuro), kuchnia, lazienka, salon, przedpokoj, sypialnia (Sypialnia/Pokój kota). Wynik ok=true znaczy tylko, że polecenie wysłano lub zaplanowano, a nie że Zgredek już jedzie: powiedz użytkownikowi treść pola message, nie mów 'Zgredek rozpoczął'.";
          mode = "parallel";
          fields = {
            rooms = {
              name = "Pokoje";
              description = "ID pokoi po przecinku (np. moj_pokoj,lazienka) albo puste/all dla całego domu.";
              selector.text = { };
            };
            exclude_rooms = {
              name = "Wykluczone pokoje";
              description = "ID pokoi do pominięcia po przecinku (np. sypialnia).";
              selector.text = { };
            };
            without_mop = {
              name = "Bez mopowania";
              description = "Ustaw true TYLKO gdy użytkownik prosi bez mopowania lub samo odkurzanie. Domyślnie false (vac + mop).";
              default = false;
              selector.boolean = { };
            };
            delay_minutes = {
              name = "Opóźnienie w minutach";
              description = "Za ile minut rozpocząć sprzątanie (0 = teraz, 30 = za pół godziny, 60 = za godzinę).";
              default = 0;
              selector.number = {
                min = 0;
                max = 1440;
                step = 1;
              };
            };
          };
          sequence = [
            {
              variables = {
                valid_room_keys = [
                  "moj_pokoj"
                  "mój pokój"
                  "moj pokoj"
                  "moim pokoju"
                  "mojego pokoju"
                  "biuro"
                  "biurze"
                  "biura"
                  "kuchnia"
                  "kuchni"
                  "kuchnię"
                  "kuchnie"
                  "lazienka"
                  "łazienka"
                  "łazience"
                  "łazienkę"
                  "łazienki"
                  "lazience"
                  "lazienke"
                  "salon"
                  "salonie"
                  "salonu"
                  "przedpokoj"
                  "przedpokój"
                  "przedpokoju"
                  "korytarz"
                  "korytarzu"
                  "hol"
                  "holu"
                  "sypialnia"
                  "sypialni"
                  "sypialnię"
                  "sypialnie"
                  "pokój kota"
                  "pokoju kota"
                  "pokoj kota"
                ];
                whole_home_keys = [
                  "all"
                  "cały dom"
                  "caly dom"
                  "całe mieszkanie"
                  "cale mieszkanie"
                  "wszędzie"
                  "wszedzie"
                  "wszystkie"
                ];
                raw_rooms_list = ''
                  {% set raw = rooms if (rooms is iterable and rooms is not string) else (rooms | default("") | string).split(",") %}
                  {% set ns = namespace(items=[]) %}
                  {% for item in raw %}
                    {% set k = item | string | trim | lower | regex_replace("^(w|we|na|do)\\s+", "") | trim %}
                    {% if k | length > 0 %}
                      {% set ns.items = ns.items + [k] %}
                    {% endif %}
                  {% endfor %}
                  {{ ns.items }}
                '';
              };
            }
            {
              variables = {
                unknown_rooms = ''
                  {% set ns = namespace(bad=[]) %}
                  {% for k in raw_rooms_list %}
                    {% if (k not in valid_room_keys) and (k not in whole_home_keys) %}
                      {% set ns.bad = ns.bad + [k] %}
                    {% endif %}
                  {% endfor %}
                  {{ ns.bad }}
                '';
                has_valid_room = ''
                  {% set ns = namespace(ok=false) %}
                  {% for k in raw_rooms_list %}
                    {% if (k in valid_room_keys) or (k in whole_home_keys) %}
                      {% set ns.ok = true %}
                    {% endif %}
                  {% endfor %}
                  {{ ns.ok }}
                '';
              };
            }
            {
              # Refuse to silently vacuum the entire apartment when the caller
              # explicitly asked for a room name that does not exist on the map.
              "if" = [
                {
                  condition = "template";
                  value_template = "{{ (raw_rooms_list | length > 0) and (not has_valid_room) }}";
                }
              ];
              "then" = [
                {
                  variables.result = {
                    ok = false;
                    unknown_rooms = "{{ unknown_rooms }}";
                    message = "Nie rozpoznaję pokoju: {{ unknown_rooms | join(', ') }}. Dostępne pokoje to: mój pokój (biuro), kuchnia, łazienka, salon, przedpokój i sypialnia (pokój kota).";
                  };
                }
                {
                  stop = "Nieznany pokój";
                  response_variable = "result";
                }
              ];
            }
            {
              # Non-blocking launch so delayed jobs return immediately and allow
              # another tool (e.g. Spotify, climate) to run in the same voice command.
              action = "script.turn_on";
              target.entity_id = "script.sprzataj_dom_wykonaj";
              data.variables = {
                rooms = "{{ rooms | default('') }}";
                exclude_rooms = "{{ exclude_rooms | default('') }}";
                without_mop = "{{ without_mop | default(false) | bool(false) }}";
                delay_minutes = "{{ delay_minutes | default(0) | int(0) }}";
              };
            }
            {
              # Says only what is known now: the order is sent (or scheduled),
              # not that Zgredek is moving. The run above checks that it set
              # off and says so out loud on the laptop if it never did.
              variables = {
                vacuum_online = "{{ states('vacuum.zgredek') not in ['unavailable', 'unknown'] }}";
                delay_num = "{{ delay_minutes | default(0) | int(0) }}";
                what = "{{ 'samo odkurzanie' if (without_mop | default(false) | bool(false)) else 'odkurzanie z mopowaniem' }}";
                where = ''
                  {% set disp = {'moj_pokoj': 'mój pokój', 'lazienka': 'łazienka', 'przedpokoj': 'przedpokój'} %}
                  {% set excl = (exclude_rooms | default("") | string).replace("_", " ") | trim %}
                  {% if raw_rooms_list | length == 0 or raw_rooms_list | select('in', whole_home_keys) | list | length > 0 %}
                    cały dom{{ ' oprócz: ' ~ excl if excl | length > 0 else "" }}
                  {% else %}
                    {% set ns = namespace(n=[]) %}
                    {% for k in raw_rooms_list %}{% set ns.n = ns.n + [disp.get(k, k)] %}{% endfor %}
                    {{ ns.n | join(', ') }}
                  {% endif %}
                '';
              };
            }
            {
              variables.result = {
                ok = true;
                rooms = "{{ rooms | default('') }}";
                exclude_rooms = "{{ exclude_rooms | default('') }}";
                without_mop = "{{ without_mop | default(false) | bool(false) }}";
                delay_minutes = "{{ delay_num }}";
                vacuum_online = "{{ vacuum_online }}";
                started_yet = false;
                message = ''
                  {% if delay_num > 0 %}Zaplanowałem {{ what }} ({{ where }}) za {{ delay_num }} min.{% if not vacuum_online %} Zgredek w tej chwili nie odpowiada, ale do tego czasu zwykle wraca.{% endif %}{% elif vacuum_online %}Wysyłam Zgredka: {{ what }} ({{ where }}). Jeśli nie ruszy w ciągu kilku minut, powiem o tym.{% else %}Zgredek teraz nie odpowiada (brak połączenia z chmurą Ecovacs). Będę próbować przez kilkanaście minut i powiem, jeśli się nie uda.{% endif %}
                '';
              };
            }
            {
              stop = "";
              response_variable = "result";
            }
          ];
        };
        anuluj_zaplanowane_sprzatanie = {
          alias = "Anuluj zaplanowane sprzątanie";
          description = "Anuluje oczekujące, opóźnione sprzątanie odkurzacza Zgredek.";
          sequence = [
            {
              action = "script.turn_off";
              target.entity_id = "script.sprzataj_dom_wykonaj";
            }
          ];
        };
        steruj_klimatyzacja_wykonaj = {
          alias = "Steruj klimatyzacją (wykonanie)";
          # Parallel so compound multi-room or delayed AC commands (e.g. cool salon
          # now + turn off sypialnia, or nawiew in 5 min) never cancel each other.
          mode = "parallel";
          max = 10;
          sequence = [
            {
              "if" = [
                {
                  condition = "template";
                  value_template = "{{ delay_minutes | default(0) | int(0) > 0 }}";
                }
              ];
              "then" = [
                {
                  delay.minutes = "{{ delay_minutes | int(0) }}";
                }
              ];
            }
            {
              variables = {
                mode_map = {
                  wietrzenie = "fan_only";
                  wentylacja = "fan_only";
                  "wentylację" = "fan_only";
                  wentylacje = "fan_only";
                  nawiew = "fan_only";
                  wentylator = "fan_only";
                  fan = "fan_only";
                  fan_only = "fan_only";
                  "chłodzenie" = "cool";
                  chlodzenie = "cool";
                  "chłódź" = "cool";
                  chlodz = "cool";
                  cool = "cool";
                  grzanie = "heat";
                  ogrzewanie = "heat";
                  grzej = "heat";
                  heat = "heat";
                  osuszanie = "dry";
                  osusz = "dry";
                  dry = "dry";
                  auto = "auto";
                  automatyczny = "auto";
                  automatyczne = "auto";
                  "wyłącz" = "off";
                  wylacz = "off";
                  stop = "off";
                  off = "off";
                };
                fan_map = {
                  auto = "auto";
                  automatyczny = "auto";
                  cichy = "low";
                  cicho = "low";
                  niski = "low";
                  wolny = "low";
                  low = "low";
                  "medium low" = "medium low";
                  "średnio niski" = "medium low";
                  "średni" = "medium";
                  sredni = "medium";
                  medium = "medium";
                  "medium high" = "medium high";
                  "średnio wysoki" = "medium high";
                  wysoki = "high";
                  szybki = "high";
                  mocny = "high";
                  max = "high";
                  high = "high";
                };
                room_map = {
                  moj_pokoj = "moj_pokoj";
                  "mój pokój" = "moj_pokoj";
                  "moj pokoj" = "moj_pokoj";
                  "moim pokoju" = "moj_pokoj";
                  "mojego pokoju" = "moj_pokoj";
                  biuro = "moj_pokoj";
                  biurze = "moj_pokoj";
                  biura = "moj_pokoj";
                  kuchnia = "kuchnia";
                  kuchni = "kuchnia";
                  "kuchnię" = "kuchnia";
                  kuchnie = "kuchnia";
                  lazienka = "lazienka";
                  "łazienka" = "lazienka";
                  "łazience" = "lazienka";
                  "łazienkę" = "lazienka";
                  "łazienki" = "lazienka";
                  lazience = "lazienka";
                  lazienke = "lazienka";
                  salon = "salon";
                  salonie = "salon";
                  salonu = "salon";
                  "w salonie" = "salon";
                  przedpokoj = "przedpokoj";
                  "przedpokój" = "przedpokoj";
                  przedpokoju = "przedpokoj";
                  korytarz = "przedpokoj";
                  korytarzu = "przedpokoj";
                  hol = "przedpokoj";
                  holu = "przedpokoj";
                  sypialnia = "sypialnia";
                  sypialni = "sypialnia";
                  "sypialnię" = "sypialnia";
                  sypialnie = "sypialnia";
                  "w sypialni" = "sypialnia";
                  "pokój kota" = "sypialnia";
                  "pokoju kota" = "sypialnia";
                  "pokoj kota" = "sypialnia";
                };
                raw_mode = "{{ mode | default('') | string | trim | lower }}";
                raw_fan = "{{ fan_mode | default('') | string | trim | lower }}";
                raw_room = "{{ room | default('') | string | trim | lower }}";
                temp_num = "{{ temperature | default(0) | float(0) }}";
              };
            }
            {
              variables = {
                # Policy: plain "włącz klimatyzację" without temperature => fan_only (nawiew);
                # when a target temperature (16-30°C) is given (unless heat/dry/off) => cool (real AC).
                hvac_mode = ''
                  {% set explicit = mode_map[raw_mode] if raw_mode in mode_map else "" %}
                  {% if explicit == 'off' %}
                    off
                  {% elif explicit in ['heat', 'dry'] %}
                    {{ explicit }}
                  {% elif temp_num >= 16 and temp_num <= 30 %}
                    cool
                  {% elif explicit in ['cool', 'fan_only', 'auto'] %}
                    {{ explicit }}
                  {% else %}
                    fan_only
                  {% endif %}
                '';
                mapped_fan = "{{ fan_map[raw_fan] if raw_fan in fan_map else '' }}";
                mapped_room = "{{ room_map[raw_room] if raw_room in room_map else raw_room }}";
              };
            }
            {
              variables = {
                clean_hvac = "{{ hvac_mode | trim }}";
                target_climates = ''
                  {% if entity_id | default("") | string | trim | length > 0 and states(entity_id | string | trim) not in ["unknown", "unavailable"] %}
                    {{ [entity_id | string | trim] }}
                  {% elif mapped_room | length > 0 %}
                    {{ area_entities(mapped_room) | select("match", "^climate\\.") | list }}
                  {% else %}
                    {{ states.climate | map(attribute="entity_id") | list }}
                  {% endif %}
                '';
              };
            }
            {
              variables = {
                online = "{{ target_climates | select('has_value') | list }}";
                offline = "{{ target_climates | reject('has_value') | list }}";
              };
            }
            {
              "if" = [
                {
                  condition = "template";
                  value_template = "{{ online | length > 0 }}";
                }
              ];
              "then" = [
                {
                  # This command wins over an older one still waiting for the
                  # unit to come back.
                  variables.waiting = "{{ online | map('area_id') | reject('none') | map('regex_replace', '^', 'script.klimatyzacja_ponow_') | select('is_state', 'on') | list }}";
                }
                {
                  "if" = [
                    {
                      condition = "template";
                      value_template = "{{ waiting | length > 0 }}";
                    }
                  ];
                  "then" = [
                    {
                      action = "script.turn_off";
                      continue_on_error = true;
                      target.entity_id = "{{ waiting }}";
                    }
                  ];
                }
                {
                  action = "climate.set_hvac_mode";
                  target.entity_id = "{{ online }}";
                  data.hvac_mode = "{{ clean_hvac }}";
                }
                {
                  "if" = [
                    {
                      condition = "template";
                      value_template = "{{ temp_num >= 16 and temp_num <= 30 and clean_hvac in ['auto', 'cool', 'heat', 'dry'] }}";
                    }
                  ];
                  "then" = [
                    {
                      action = "climate.set_temperature";
                      target.entity_id = "{{ online }}";
                      data.temperature = "{{ temp_num }}";
                    }
                  ];
                }
                {
                  "if" = [
                    {
                      condition = "template";
                      value_template = "{{ mapped_fan | length > 0 and clean_hvac != 'off' }}";
                    }
                  ];
                  "then" = [
                    {
                      action = "climate.set_fan_mode";
                      target.entity_id = "{{ online }}";
                      data.fan_mode = "{{ mapped_fan }}";
                    }
                  ];
                }
              ];
            }
            {
              # A unit that dropped off the Wi-Fi gets the command when it
              # comes back (see acRetryScript), which then says how it went.
              "if" = [
                {
                  condition = "template";
                  value_template = "{{ offline | length > 0 }}";
                }
              ];
              "then" = [
                {
                  repeat = {
                    for_each = "{{ offline }}";
                    sequence = [
                      {
                        action = "script.turn_on";
                        continue_on_error = true;
                        target.entity_id = "script.klimatyzacja_ponow_{{ area_id(repeat.item) or 'brak' }}";
                        data.variables = {
                          entity = "{{ repeat.item }}";
                          hvac = "{{ clean_hvac }}";
                          temperature = "{{ temp_num }}";
                          fan = "{{ mapped_fan }}";
                        };
                      }
                    ];
                  };
                }
              ];
            }
          ];
        };
        steruj_klimatyzacja = {
          alias = "Steruj klimatyzacją";
          description = "Steruje klimatyzacją Gree w konkretnym pokoju (room='salon' lub room='sypialnia') albo we wszystkich pokojach (room=''). ZASADY: (1) Samo 'włącz klimatyzację' bez temperatury = TYLKO NAWIEW (mode='fan_only'). (2) Jeśli użytkownik poda temperaturę (np. na 22 stopnie) = PRAWDZIWA KLIMATYZACJA/CHŁODZENIE (mode='cool', temperature=22; albo mode='heat' jeśli wyraźnie prosi o grzanie). (3) 'wyłącz' = mode='off'. Obsługuje opóźnienie delay_minutes. Zawsze używaj tego skryptu zamiast HassTurnOn/HassTurnOff na klimatyzacji. Klimatyzator, który wypadł z Wi-Fi, dostanie polecenie, gdy wróci (do 15 minut). Powiedz użytkownikowi treść pola message z wyniku.";
          mode = "parallel";
          max = 10;
          fields = {
            mode = {
              name = "Tryb pracy";
              description = "Tryb: fan_only (domyślnie przy 'włącz klimatyzację' bez temperatury oraz dla nawiewu/wietrzenia), cool (chłodzenie — zawsze gdy podana temperatura, np. 22 stopnie), heat (grzanie), dry (osuszanie), off (wyłącz).";
              default = "fan_only";
              selector.text = { };
            };
            room = {
              name = "Pokój";
              description = "Pokój: 'salon' albo 'sypialnia'. Zawsze podaj, jeśli użytkownik wymienił pokój! Zostaw puste tylko gdy ma dotyczyć obu klimatyzatorów.";
              default = "";
              selector.text = { };
            };
            temperature = {
              name = "Temperatura";
              description = "Docelowa temperatura w stopniach Celsjusza (16-30). Podanie temperatury automatycznie włącza chłodzenie (cool), chyba że wybrano grzanie (heat).";
              default = 0;
              selector.number = {
                min = 0;
                max = 30;
                step = 1;
              };
            };
            fan_mode = {
              name = "Prędkość nawiewu";
              description = "Opcjonalna prędkość wentylatora: auto, low, medium low, medium, medium high, high.";
              default = "";
              selector.text = { };
            };
            delay_minutes = {
              name = "Opóźnienie w minutach";
              description = "Za ile minut wykonać polecenie (0 = teraz, 5 = za 5 minut, 60 = za godzinę).";
              default = 0;
              selector.number = {
                min = 0;
                max = 1440;
                step = 1;
              };
            };
          };
          sequence = [
            {
              variables = {
                room_map = {
                  salon = "salon";
                  salonie = "salon";
                  salonu = "salon";
                  "w salonie" = "salon";
                  sypialnia = "sypialnia";
                  sypialni = "sypialnia";
                  "sypialnię" = "sypialnia";
                  sypialnie = "sypialnia";
                  "w sypialni" = "sypialnia";
                  "pokój kota" = "sypialnia";
                  "pokoju kota" = "sypialnia";
                  "pokoj kota" = "sypialnia";
                };
                raw_room = "{{ room | default('') | string | trim | lower }}";
                raw_mode = "{{ mode | default('') | string | trim | lower }}";
                temp_num = "{{ temperature | default(0) | float(0) }}";
                delay_num = "{{ delay_minutes | default(0) | int(0) }}";
              };
            }
            {
              variables = {
                mapped_room = "{{ room_map[raw_room] if raw_room in room_map else raw_room }}";
                resolved_mode = ''
                  {% if raw_mode in ['off', 'wyłącz', 'wylacz', 'stop'] %}
                    off
                  {% elif raw_mode in ['heat', 'grzanie', 'ogrzewanie', 'grzej'] %}
                    heat
                  {% elif raw_mode in ['dry', 'osuszanie', 'osusz'] %}
                    dry
                  {% elif temp_num >= 16 and temp_num <= 30 %}
                    cool
                  {% elif raw_mode in ['cool', 'chłodzenie', 'chlodzenie', 'chłódź', 'chlodz'] %}
                    cool
                  {% elif raw_mode in ['auto', 'automatyczny', 'automatyczne'] %}
                    auto
                  {% else %}
                    fan_only
                  {% endif %}
                '';
              };
            }
            {
              variables = {
                clean_mode = "{{ resolved_mode | trim }}";
                target_climates = ''
                  {% if mapped_room | length > 0 %}
                    {{ area_entities(mapped_room) | select("match", "^climate\\.") | list }}
                  {% else %}
                    {{ states.climate | map(attribute="entity_id") | list }}
                  {% endif %}
                '';
              };
            }
            {
              "if" = [
                {
                  condition = "template";
                  value_template = "{{ target_climates | length == 0 }}";
                }
              ];
              "then" = [
                {
                  variables.result = {
                    ok = false;
                    room = "{{ mapped_room }}";
                    message = "W pokoju {{ mapped_room }} nie ma klimatyzacji. Klimatyzatory są w salonie i w sypialni.";
                  };
                }
                {
                  stop = "Brak klimatyzacji w wybranym pokoju";
                  response_variable = "result";
                }
              ];
            }
            {
              # Non-blocking launch so delayed AC jobs return immediately and allow
              # other tools (vacuum, Spotify, second AC room) to run in the same turn.
              action = "script.turn_on";
              target.entity_id = "script.steruj_klimatyzacja_wykonaj";
              data.variables = {
                mode = "{{ clean_mode }}";
                room = "{{ mapped_room }}";
                temperature = "{{ temp_num }}";
                fan_mode = "{{ fan_mode | default('') }}";
                delay_minutes = "{{ delay_num }}";
              };
            }
            {
              # A Gree unit that dropped off the Wi-Fi shows as unavailable and
              # Home Assistant silently skips it, so say which one didn't answer
              # instead of reporting that the AC is on.
              variables = {
                online = "{{ target_climates | select('has_value') | list }}";
                offline = "{{ target_climates | reject('has_value') | list }}";
                mode_pl = "{{ {'fan_only': 'nawiew', 'cool': 'chłodzenie', 'heat': 'grzanie', 'dry': 'osuszanie', 'auto': 'tryb automatyczny', 'off': 'wyłączenie klimatyzacji'}.get(clean_mode, clean_mode) }}";
              };
            }
            {
              variables = {
                online_rooms = "{% for e in online %}{{ (area_name(e) or state_attr(e, 'friendly_name') or e) | lower }}{{ ' i ' if not loop.last }}{% endfor %}";
                offline_rooms = "{% for e in offline %}{{ (area_name(e) or state_attr(e, 'friendly_name') or e) | lower }}{{ ' i ' if not loop.last }}{% endfor %}";
                what = "{{ mode_pl }}{{ ' na ' ~ (temp_num | int) ~ (' stopnie' if ((temp_num | int) % 10 in [2, 3, 4] and (temp_num | int) % 100 not in [12, 13, 14]) else ' stopni') if (temp_num >= 16 and temp_num <= 30 and clean_mode in ['cool', 'heat', 'auto', 'dry']) else '' }}";
              };
            }
            {
              variables.result = {
                ok = "{{ delay_num > 0 or online | length > 0 or offline | length > 0 }}";
                mode = "{{ clean_mode }}";
                room = "{{ mapped_room if (mapped_room | length > 0) else 'wszystkie' }}";
                targets = "{{ online }}";
                not_responding = "{{ offline }}";
                temperature = "{{ temp_num }}";
                delay_minutes = "{{ delay_num }}";
                message = ''
                  {% if delay_num > 0 %}Zaplanowałem {{ what }} ({{ online_rooms if online_rooms else offline_rooms }}) za {{ delay_num }} min.{% if offline %} Uwaga: klimatyzator ({{ offline_rooms }}) teraz nie odpowiada.{% endif %}{% elif online %}{{ 'Wyłączam klimatyzację' if clean_mode == 'off' else 'Włączam ' ~ what }}: {{ online_rooms }}.{% if offline %} Klimatyzator ({{ offline_rooms }}) wypadł z Wi-Fi, przełączę go, gdy wróci.{% endif %}{% else %}Klimatyzator ({{ offline_rooms }}) wypadł teraz z Wi-Fi. Przełączę go, gdy tylko wróci, czekam do kwadransa, i dam znać.{% endif %}
                '';
              };
            }
            {
              stop = "";
              response_variable = "result";
            }
          ];
        };
        anuluj_zaplanowana_klimatyzacje = {
          alias = "Anuluj zaplanowaną klimatyzację";
          description = "Anuluje oczekujące, opóźnione włączenie lub zmianę trybu klimatyzacji.";
          sequence = [
            {
              action = "script.turn_off";
              target.entity_id = [
                "script.steruj_klimatyzacja_wykonaj"
                "script.klimatyzacja_ponow_salon"
                "script.klimatyzacja_ponow_sypialnia"
              ];
            }
          ];
        };
        # One waiting retry per room; see acRetryScript at the top.
        klimatyzacja_ponow_salon = acRetryScript;
        klimatyzacja_ponow_sypialnia = acRetryScript;
        odtworz_spotify_wykonaj = {
          alias = "Odtwórz Spotify (wykonanie)";
          mode = "parallel";
          max = 5;
          sequence = [
            {
              "if" = [
                {
                  condition = "template";
                  value_template = "{{ delay_minutes | default(0) | int(0) > 0 }}";
                }
              ];
              "then" = [
                {
                  delay.minutes = "{{ delay_minutes | int(0) }}";
                }
              ];
            }
            {
              "if" = [
                {
                  condition = "template";
                  value_template = "{{ use_ma | default(true) | bool(true) }}";
                }
              ];
              "then" = [
                {
                  "if" = [
                    {
                      condition = "template";
                      value_template = "{{ state_attr(player, 'volume_level') is none or (state_attr(player, 'volume_level') | float(0)) < 0.05 }}";
                    }
                  ];
                  "then" = [
                    {
                      action = "media_player.volume_set";
                      continue_on_error = true;
                      target.entity_id = "{{ player }}";
                      data.volume_level = 0.65;
                    }
                  ];
                }
                {
                  action = "music_assistant.play_media";
                  continue_on_error = true;
                  target.entity_id = "{{ player }}";
                  data = {
                    media_id = "{{ query }}";
                    media_type = "{{ media_type | default('playlist') }}";
                    enqueue = "replace";
                    radio_mode = "{{ (media_type | default('playlist')) in ['track', 'artist'] }}";
                  };
                }
                {
                  wait_template = "{{ is_state(player, 'playing') }}";
                  timeout = "00:00:20";
                  continue_on_timeout = true;
                }
                {
                  # Spotify plays one stream per account: ask once more so the
                  # newest start takes it over from the phone.
                  "if" = [
                    {
                      condition = "template";
                      value_template = "{{ not is_state(player, 'playing') }}";
                    }
                  ];
                  "then" = [
                    {
                      action = "music_assistant.play_media";
                      continue_on_error = true;
                      target.entity_id = "{{ player }}";
                      data = {
                        media_id = "{{ query }}";
                        media_type = "{{ media_type | default('playlist') }}";
                        enqueue = "replace";
                        radio_mode = "{{ (media_type | default('playlist')) in ['track', 'artist'] }}";
                      };
                    }
                    {
                      wait_template = "{{ is_state(player, 'playing') }}";
                      timeout = "00:00:15";
                      continue_on_timeout = true;
                    }
                  ];
                }
                {
                  "if" = [
                    {
                      condition = "template";
                      value_template = "{{ is_state(player, 'playing') }}";
                    }
                  ];
                  "then" = [
                    {
                      action = "script.turn_on";
                      target.entity_id = "script.spotify_przejmij_konto";
                      data.variables = {
                        player = "{{ player }}";
                        query = "{{ query }}";
                        media_type = "{{ media_type | default('playlist') }}";
                        label = "{{ label | default(query) }}";
                      };
                    }
                  ];
                }
                {
                  # A delayed start has nobody waiting for an answer, so say it.
                  "if" = [
                    {
                      condition = "template";
                      value_template = "{{ not is_state(player, 'playing') }}";
                    }
                  ];
                  "then" = [
                    {
                      action = "assist_satellite.announce";
                      continue_on_error = true;
                      target.entity_id = "assist_satellite.laptop";
                      data = {
                        message = "Nie udało się włączyć muzyki: {{ label | default(query) }}.";
                        preannounce = false;
                      };
                    }
                  ];
                }
              ];
              "else" = [
                {
                  action = "media_player.select_source";
                  target.entity_id = "{{ player }}";
                  data.source = "{{ source }}";
                }
                {
                  action = "media_player.play_media";
                  target.entity_id = "{{ player }}";
                  data = {
                    media_content_type = "{{ media_type | default('playlist') }}";
                    media_content_id = "{{ query }}";
                  };
                }
              ];
            }
          ];
        };
        spotify_przejmij_konto = {
          alias = "Spotify: przejmij konto od telefonu";
          # Internal, not exposed to Assist. Music Assistant stops its queue when
          # the Spotify account starts playing on another device; right after
          # Bob's start that is the phone still holding the account, so start
          # once more (the newest start wins) and say so if that fails too.
          mode = "parallel";
          max = 5;
          sequence = [
            {
              wait_template = "{{ not is_state(player, 'playing') }}";
              timeout = "00:00:12";
              continue_on_timeout = true;
            }
            {
              "if" = [
                {
                  condition = "template";
                  value_template = "{{ wait.completed }}";
                }
              ];
              "then" = [
                {
                  action = "music_assistant.play_media";
                  continue_on_error = true;
                  target.entity_id = "{{ player }}";
                  data = {
                    media_id = "{{ query }}";
                    media_type = "{{ media_type }}";
                    enqueue = "replace";
                    radio_mode = "{{ media_type in ['track', 'artist'] }}";
                  };
                }
                {
                  wait_template = "{{ is_state(player, 'playing') }}";
                  timeout = "00:00:15";
                  continue_on_timeout = true;
                }
                {
                  "if" = [
                    {
                      condition = "template";
                      value_template = "{{ not is_state(player, 'playing') }}";
                    }
                  ];
                  "then" = [
                    {
                      action = "assist_satellite.announce";
                      continue_on_error = true;
                      target.entity_id = "assist_satellite.laptop";
                      data = {
                        message = "Muzyka zgasła, bo Spotify gra teraz na innym urządzeniu. Jedno konto Spotify gra tylko w jednym miejscu naraz.";
                        preannounce = false;
                      };
                    }
                  ];
                }
              ];
            }
          ];
        };
        odtworz_spotify = {
          alias = "Odtwórz Spotify";
          description = "Włącza muzykę, playlistę, wykonawcę lub gatunek na Spotify przez Music Assistant (np. jazz, świąteczna muzyka, rock, chill) teraz lub z opóźnieniem delay_minutes, na wybranym urządzeniu (domyślnie laptop; obsługuje też mac, telewizor/tv, iphone). Użyj tego skryptu ZAWSZE, gdy użytkownik prosi o włączenie muzyki lub playlisty — nawet jeśli nie wymieni słowa 'Spotify'. Do query podaj samą muzykę (np. 'jazz'), bez słów 'włącz', 'na Spotify', 'teraz'. Powiedz użytkownikowi treść pola message z wyniku.";
          mode = "parallel";
          max = 5;
          fields = {
            query = {
              name = "Muzyka lub playlista";
              description = "Czego szukać na Spotify (np. jazz, świąteczna muzyka, rock, chill, Miles Davis).";
              required = true;
              selector.text = { };
            };
            media_type = {
              name = "Typ treści";
              description = "Opcjonalny typ: playlist (domyślnie), track, artist, album, radio.";
              default = "playlist";
              selector.text = { };
            };
            target_device = {
              name = "Urządzenie docelowe";
              description = "Gdzie grać muzykę: laptop (domyślnie), mac (lub komputer), telewizor (lub tv), iphone (lub telefon).";
              default = "laptop";
              selector.text = { };
            };
            delay_minutes = {
              name = "Opóźnienie w minutach";
              description = "Za ile minut włączyć muzykę (0 = teraz, 10 = za 10 minut, 60 = za godzinę).";
              default = 0;
              selector.number = {
                min = 0;
                max = 1440;
                step = 1;
              };
            };
          };
          sequence = [
            {
              variables = {
                clean_query = ''
                  {% set q = (query | default("") | string | trim) %}
                  {% set cleaned = q
                    | regex_replace("(?i)\\b(na\\s+spotify|w\\s+spotify|spotify|playlist[aęey]|teraz|od\\s+razu|na\\s+macu|na\\s+maku|na\\s+macbooku|na\\s+komputerze|na\\s+telewizorze|na\\s+tv|na\\s+philipsie|na\\s+laptopie|na\\s+iphonie|na\\s+ajfonie|na\\s+telefonie)\\b", "")
                    | regex_replace("(?i)^muzyk[aęei]\\s+", "")
                    | regex_replace("\\s+", " ") | trim %}
                  {{ cleaned if (cleaned | length > 0) else q }}
                '';
                raw_type = "{{ media_type | default('playlist') | string | trim | lower }}";
                raw_device = "{{ target_device | default('laptop') | string | trim | lower }}";
                delay_num = "{{ delay_minutes | default(0) | int(0) }}";
                all_ma = ''
                  {{ states.media_player
                    | selectattr("attributes.mass_player_type", "defined")
                    | rejectattr("state", "in", ["unavailable", "unknown"])
                    | map(attribute="entity_id")
                    | list }}
                '';
                spotify_players = "{{ states.media_player | selectattr('entity_id', 'match', '^media_player\\.spotify') | rejectattr('state', 'in', ['unavailable', 'unknown']) | map(attribute='entity_id') | list }}";
              };
            }
            {
              variables = {
                clean_type = "{{ raw_type if raw_type in ['playlist', 'track', 'artist', 'album', 'radio', 'podcast', 'audiobook'] else 'playlist' }}";
                wanted_device = ''
                  {% if raw_device is search('tv|telewiz|philips|oled') %}
                    tv
                  {% elif raw_device is search('mac|mak|komputer') %}
                    mac
                  {% elif raw_device is search('iphone|ajfon|telefon') %}
                    iphone
                  {% else %}
                    laptop
                  {% endif %}
                '';
              };
            }
            {
              variables = {
                selected_ma = ''
                  {% set d = wanted_device | trim %}
                  {% if d == 'tv' %}
                    {{ all_ma | select('search', '(?i)(oled|philips|tv|65oled|cast)') | list }}
                  {% elif d == 'mac' %}
                    {% set airplay_mac = all_ma | select('search', '(?i)(mac_mini|macbook|imac|airplay)') | list %}
                    {% set web_mac = all_ma | select('search', '(?i)(mac|chrome)') | list %}
                    {{ airplay_mac if (airplay_mac | length > 0) else web_mac }}
                  {% elif d == 'iphone' %}
                    {{ [] }}
                  {% else %}
                    {% set laptop_ma = all_ma | select('search', '(?i)laptop') | list %}
                    {{ laptop_ma if (laptop_ma | length > 0) else all_ma }}
                  {% endif %}
                '';
                selected_spotify_source = ''
                  {% set d = wanted_device | trim %}
                  {% if spotify_players | length > 0 %}
                    {% set sources = state_attr(spotify_players[0], 'source_list') or [] %}
                    {% if d == 'iphone' %}
                      {{ sources | select('search', '(?i)iphone') | list }}
                    {% elif d == 'mac' %}
                      {{ sources | select('search', '(?i)mac') | list }}
                    {% elif d == 'tv' %}
                      {{ sources | select('search', '(?i)(oled|philips|tv)') | list }}
                    {% else %}
                      {{ [] }}
                    {% endif %}
                  {% else %}
                    {{ [] }}
                  {% endif %}
                '';
              };
            }
            {
              variables = {
                found = { };
                pick = { };
                playing = false;
              };
            }
            {
              # Look the music up first and play what was found, by its URI:
              # Music Assistant's lookup by name only fails ("Could not resolve
              # ['jazz'] to playable media item") and gives no reason. An empty
              # search almost always means its Spotify provider is signed out.
              "if" = [
                {
                  condition = "template";
                  value_template = "{{ selected_ma | length > 0 }}";
                }
              ];
              "then" = [
                {
                  action = "music_assistant.search";
                  continue_on_error = true;
                  data = {
                    config_entry_id = "{{ config_entry_id(selected_ma[0]) }}";
                    name = "{{ clean_query }}";
                    media_type = "{{ ([clean_type] + ['playlist', 'artist', 'track']) | unique | list }}";
                    limit = 5;
                  };
                  response_variable = "found";
                }
                {
                  variables.pick = ''
                    {% set keys = {'playlist': 'playlists', 'track': 'tracks', 'artist': 'artists', 'album': 'albums', 'radio': 'radio', 'podcast': 'podcasts', 'audiobook': 'audiobooks'} %}
                    {% set ns = namespace(item={}) %}
                    {% for t in ([clean_type] + ['playlist', 'artist', 'track']) | unique %}
                      {% set items = (found or {}).get(keys.get(t, t), []) | selectattr('uri', 'defined') | list %}
                      {% if not ns.item and items | length > 0 %}
                        {% set ns.item = {'uri': items[0].uri, 'type': t, 'name': items[0].name} %}
                      {% endif %}
                    {% endfor %}
                    {{ ns.item | tojson }}
                  '';
                }
              ];
            }
            {
              "if" = [
                {
                  condition = "template";
                  value_template = "{{ selected_ma | length > 0 and not pick }}";
                }
              ];
              "then" = [
                {
                  variables.result = {
                    ok = false;
                    query = "{{ clean_query }}";
                    message = "Nie mogę znaleźć „{{ clean_query }}” na Spotify. Music Assistant najpewniej stracił połączenie ze Spotify: trzeba je ponownie połączyć w ustawieniach Music Assistant, w dostawcach muzyki.";
                  };
                }
                {
                  stop = "Nie znaleziono muzyki";
                  response_variable = "result";
                }
              ];
            }
            {
              "if" = [
                {
                  condition = "template";
                  value_template = "{{ selected_ma | length > 0 }}";
                }
              ];
              "then" = [
                {
                  "if" = [
                    {
                      condition = "template";
                      value_template = "{{ delay_num > 0 }}";
                    }
                  ];
                  "then" = [
                    {
                      action = "script.turn_on";
                      target.entity_id = "script.odtworz_spotify_wykonaj";
                      data.variables = {
                        use_ma = true;
                        player = "{{ selected_ma[0] }}";
                        query = "{{ pick.uri }}";
                        media_type = "{{ pick.type }}";
                        label = "{{ pick.name }}";
                        delay_minutes = "{{ delay_num }}";
                      };
                    }
                  ];
                  "else" = [
                    {
                      # Guard against Snapcast/Cast players reporting None or 0% volume
                      # while idle/after a restart so voice Spotify playback is audible.
                      "if" = [
                        {
                          condition = "template";
                          value_template = "{{ state_attr(selected_ma[0], 'volume_level') is none or (state_attr(selected_ma[0], 'volume_level') | float(0)) < 0.05 }}";
                        }
                      ];
                      "then" = [
                        {
                          action = "media_player.volume_set";
                          continue_on_error = true;
                          target.entity_id = "{{ selected_ma[0] }}";
                          data.volume_level = 0.65;
                        }
                      ];
                    }
                    {
                      action = "music_assistant.play_media";
                      continue_on_error = true;
                      target.entity_id = "{{ selected_ma[0] }}";
                      data = {
                        media_id = "{{ pick.uri }}";
                        media_type = "{{ pick.type }}";
                        enqueue = "replace";
                        radio_mode = "{{ pick.type in ['track', 'artist'] }}";
                      };
                    }
                    {
                      wait_template = "{{ is_state(selected_ma[0], 'playing') }}";
                      timeout = "00:00:15";
                      continue_on_timeout = true;
                    }
                    {
                      # Spotify plays one stream per account. While the phone
                      # still holds it, Music Assistant can lose the first start;
                      # the newest start takes the account over, so ask once more.
                      "if" = [
                        {
                          condition = "template";
                          value_template = "{{ not is_state(selected_ma[0], 'playing') }}";
                        }
                      ];
                      "then" = [
                        {
                          action = "music_assistant.play_media";
                          continue_on_error = true;
                          target.entity_id = "{{ selected_ma[0] }}";
                          data = {
                            media_id = "{{ pick.uri }}";
                            media_type = "{{ pick.type }}";
                            enqueue = "replace";
                            radio_mode = "{{ pick.type in ['track', 'artist'] }}";
                          };
                        }
                        {
                          wait_template = "{{ is_state(selected_ma[0], 'playing') }}";
                          timeout = "00:00:15";
                          continue_on_timeout = true;
                        }
                      ];
                    }
                    {
                      variables.playing = "{{ is_state(selected_ma[0], 'playing') }}";
                    }
                    {
                      # It can also lose the account a few seconds after starting.
                      "if" = [
                        {
                          condition = "template";
                          value_template = "{{ playing }}";
                        }
                      ];
                      "then" = [
                        {
                          action = "script.turn_on";
                          target.entity_id = "script.spotify_przejmij_konto";
                          data.variables = {
                            player = "{{ selected_ma[0] }}";
                            query = "{{ pick.uri }}";
                            media_type = "{{ pick.type }}";
                            label = "{{ pick.name }}";
                          };
                        }
                      ];
                    }
                  ];
                }
                {
                  variables.result = {
                    ok = "{{ delay_num > 0 or playing }}";
                    player = "{{ selected_ma[0] }}";
                    device = "{{ wanted_device | trim }}";
                    query = "{{ clean_query }}";
                    found = "{{ pick.name }}";
                    uri = "{{ pick.uri }}";
                    media_type = "{{ pick.type }}";
                    delay_minutes = "{{ delay_num }}";
                    message = "{% if delay_num > 0 %}Za {{ delay_num }} min włączę {{ pick.name }}.{% elif playing %}Gra {{ pick.name }}.{% else %}Znalazłem {{ pick.name }}, ale Music Assistant nie zaczął grać. Jeśli Spotify gra na telefonie, zatrzymaj je tam, bo jedno konto gra tylko w jednym miejscu.{% endif %}";
                  };
                }
                {
                  stop = "";
                  response_variable = "result";
                }
              ];
              "else" = [
                {
                  "if" = [
                    {
                      condition = "template";
                      value_template = "{{ (spotify_players | length > 0) and (selected_spotify_source | length > 0) }}";
                    }
                  ];
                  "then" = [
                    {
                      "if" = [
                        {
                          condition = "template";
                          value_template = "{{ delay_num > 0 }}";
                        }
                      ];
                      "then" = [
                        {
                          action = "script.turn_on";
                          target.entity_id = "script.odtworz_spotify_wykonaj";
                          data.variables = {
                            use_ma = false;
                            player = "{{ spotify_players[0] }}";
                            source = "{{ selected_spotify_source[0] }}";
                            query = "{{ clean_query }}";
                            media_type = "{{ clean_type }}";
                            delay_minutes = "{{ delay_num }}";
                          };
                        }
                      ];
                      "else" = [
                        {
                          action = "media_player.select_source";
                          target.entity_id = "{{ spotify_players[0] }}";
                          data.source = "{{ selected_spotify_source[0] }}";
                        }
                        {
                          action = "media_player.play_media";
                          target.entity_id = "{{ spotify_players[0] }}";
                          data = {
                            media_content_type = "{{ clean_type }}";
                            media_content_id = "{{ clean_query }}";
                          };
                        }
                      ];
                    }
                    {
                      variables.result = {
                        ok = true;
                        player = "{{ spotify_players[0] }}";
                        source = "{{ selected_spotify_source[0] }}";
                        query = "{{ clean_query }}";
                        delay_minutes = "{{ delay_num }}";
                      };
                    }
                    {
                      stop = "";
                      response_variable = "result";
                    }
                  ];
                  "else" = [
                    {
                      variables.result = {
                        ok = false;
                        device = "{{ wanted_device | trim }}";
                        available_players = "{{ all_ma }}";
                        message = ''
                          {% set d = wanted_device | trim %}
                          {% if d == 'iphone' %}
                            Nie widzę aktywnego Spotify Connect na iPhonie. Otwórz Spotify na iPhonie (i dodaj integrację Spotify w Home Assistant) albo poproś o odtwarzanie na laptopie, Macu lub telewizorze.
                          {% elif d == 'mac' %}
                            Nie widzę teraz odtwarzacza Mac w Music Assistant. Włącz na Macu Odbiornik AirPlay w Ustawieniach systemowych albo otwórz kartę http://music.laptop.local.
                          {% elif d == 'tv' %}
                            Nie widzę teraz telewizora w Music Assistant. Upewnij się, że telewizor Philips jest włączony i w tej samej sieci Wi-Fi.
                          {% else %}
                            Music Assistant nie jest jeszcze dodane w Home Assistant (http://homeassistant.laptop.local/config/integrations/dashboard).
                          {% endif %}
                        '';
                      };
                    }
                    {
                      stop = "Wybrany odtwarzacz nie jest dostępny";
                      response_variable = "result";
                    }
                  ];
                }
              ];
            }
          ];
        };
        steruj_muzyka = {
          alias = "Steruj muzyką";
          description = "Steruje aktualnym lub zaplanowanym odtwarzaniem muzyki: następna piosenka (next), poprzednia piosenka (previous), pauza (pause), wznów (play), głośniej (volume_up), ciszej (volume_down), konkretna głośność (volume_set + volume_percent), wycisz (mute), odcisz (unmute), anuluj zaplanowaną muzykę (cancel_scheduled). Steruje też Spotify grającym na telefonie, jeśli jest integracja Spotify. Gdy wynik ma pole message, powiedz je użytkownikowi.";
          fields = {
            command = {
              name = "Komenda";
              description = "Jedna z: next, previous, pause, play, volume_up, volume_down, volume_set, mute, unmute, cancel_scheduled.";
              required = true;
              selector.text = { };
            };
            target_device = {
              name = "Urządzenie (opcjonalnie)";
              description = "Opcjonalne urządzenie: laptop, mac, telewizor, iphone. Jeśli puste, steruje aktualnie grającym odtwarzaczem.";
              default = "";
              selector.text = { };
            };
            volume_percent = {
              name = "Głośność w procentach (0-100)";
              description = "Tylko dla command=volume_set (np. 40).";
              default = 50;
              selector.number = {
                min = 0;
                max = 100;
              };
            };
          };
          sequence = [
            {
              variables = {
                cmd = "{{ command | default('') | string | trim | lower }}";
                raw_device = "{{ target_device | default('') | string | trim | lower }}";
                all_ma = ''
                  {{ states.media_player
                    | selectattr("attributes.mass_player_type", "defined")
                    | rejectattr("state", "in", ["unavailable", "unknown"])
                    | map(attribute="entity_id")
                    | list }}
                '';
                spotify_players = "{{ states.media_player | selectattr('entity_id', 'match', '^media_player\\.spotify') | rejectattr('state', 'in', ['unavailable', 'unknown']) | map(attribute='entity_id') | list }}";
                playing_players = "{{ states.media_player | selectattr('state', 'eq', 'playing') | map(attribute='entity_id') | list }}";
                paused_players = "{{ states.media_player | selectattr('state', 'eq', 'paused') | map(attribute='entity_id') | list }}";
              };
            }
            {
              variables = {
                target_players = ''
                  {% if raw_device is search('tv|telewiz|philips|oled') %}
                    {{ all_ma | select('search', '(?i)(oled|philips|tv|65oled|cast)') | list }}
                  {% elif raw_device is search('mac|mak|komputer') %}
                    {% set airplay_mac = all_ma | select('search', '(?i)(mac_mini|macbook|imac|airplay)') | list %}
                    {% set web_mac = all_ma | select('search', '(?i)(mac|chrome)') | list %}
                    {{ airplay_mac if (airplay_mac | length > 0) else web_mac }}
                  {% elif raw_device is search('iphone|ajfon|telefon') %}
                    {{ spotify_players }}
                  {% elif raw_device is search('laptop') %}
                    {{ all_ma | select('search', '(?i)laptop') | list }}
                  {% else %}
                    {% set ma_playing = playing_players | select('in', all_ma) | list %}
                    {% set sp_playing = playing_players | select('in', spotify_players) | list %}
                    {% set other_playing = playing_players | reject('in', all_ma) | reject('in', spotify_players) | list %}
                    {% set ma_paused = paused_players | select('in', all_ma) | list %}
                    {% set sp_paused = paused_players | select('in', spotify_players) | list %}
                    {% set laptop_ma = all_ma | select('search', '(?i)laptop') | list %}
                    {% if cmd in ['play', 'resume', 'wznow', 'wznów'] %}
                      {{ ma_paused or sp_paused or ma_playing or sp_playing or laptop_ma or all_ma[:1] }}
                    {% else %}
                      {# Music Assistant first: its Spotify playback also shows on the
                         account's entity, and both would skip. Never wake an idle
                         player for next/pause/volume: starting it takes the Spotify
                         account away from the phone. #}
                      {{ ma_playing or sp_playing or other_playing or ma_paused or sp_paused or [] }}
                    {% endif %}
                  {% endif %}
                '';
              };
            }
            {
              "if" = [
                {
                  condition = "template";
                  value_template = "{{ cmd in ['cancel_scheduled', 'anuluj', 'cancel'] }}";
                }
              ];
              "then" = [
                {
                  action = "script.turn_off";
                  target.entity_id = "script.odtworz_spotify_wykonaj";
                }
                {
                  variables.result = {
                    ok = true;
                    command = "cancel_scheduled";
                  };
                }
                {
                  stop = "";
                  response_variable = "result";
                }
              ];
            }
            {
              "if" = [
                {
                  condition = "template";
                  value_template = "{{ target_players | length == 0 }}";
                }
              ];
              "then" = [
                {
                  variables.result = {
                    ok = false;
                    message = "{% if spotify_players | length == 0 %}Nic, czym steruję, teraz nie gra. Muzyką grającą na telefonie będę mógł sterować dopiero po dodaniu integracji Spotify w Home Assistant.{% else %}Nic teraz nie gra.{% endif %}";
                  };
                }
                {
                  stop = "Brak odtwarzacza";
                  response_variable = "result";
                }
              ];
            }
            {
              choose = [
                {
                  conditions = [
                    {
                      condition = "template";
                      value_template = "{{ cmd in ['next', 'skip', 'nastepna', 'następna'] }}";
                    }
                  ];
                  sequence = [
                    {
                      action = "media_player.media_next_track";
                      target.entity_id = "{{ target_players }}";
                    }
                  ];
                }
                {
                  conditions = [
                    {
                      condition = "template";
                      value_template = "{{ cmd in ['previous', 'prev', 'back', 'poprzednia'] }}";
                    }
                  ];
                  sequence = [
                    {
                      action = "media_player.media_previous_track";
                      target.entity_id = "{{ target_players }}";
                    }
                  ];
                }
                {
                  conditions = [
                    {
                      condition = "template";
                      value_template = "{{ cmd in ['pause', 'stop', 'pauza'] }}";
                    }
                  ];
                  sequence = [
                    {
                      action = "media_player.media_pause";
                      target.entity_id = "{{ target_players }}";
                    }
                  ];
                }
                {
                  conditions = [
                    {
                      condition = "template";
                      value_template = "{{ cmd in ['play', 'resume', 'wznow', 'wznów'] }}";
                    }
                  ];
                  sequence = [
                    {
                      action = "media_player.media_play";
                      target.entity_id = "{{ target_players }}";
                    }
                  ];
                }
                {
                  conditions = [
                    {
                      condition = "template";
                      value_template = "{{ cmd in ['volume_up', 'louder', 'glosniej', 'głośniej'] }}";
                    }
                  ];
                  sequence = [
                    {
                      action = "media_player.volume_up";
                      target.entity_id = "{{ target_players }}";
                    }
                  ];
                }
                {
                  conditions = [
                    {
                      condition = "template";
                      value_template = "{{ cmd in ['volume_down', 'quieter', 'ciszej'] }}";
                    }
                  ];
                  sequence = [
                    {
                      action = "media_player.volume_down";
                      target.entity_id = "{{ target_players }}";
                    }
                  ];
                }
                {
                  conditions = [
                    {
                      condition = "template";
                      value_template = "{{ cmd == 'volume_set' }}";
                    }
                  ];
                  sequence = [
                    {
                      action = "media_player.volume_set";
                      target.entity_id = "{{ target_players }}";
                      data.volume_level = "{{ ([0, [100, volume_percent | float(50)] | min] | max) / 100.0 }}";
                    }
                  ];
                }
                {
                  conditions = [
                    {
                      condition = "template";
                      value_template = "{{ cmd == 'mute' }}";
                    }
                  ];
                  sequence = [
                    {
                      action = "media_player.volume_mute";
                      target.entity_id = "{{ target_players }}";
                      data.is_volume_muted = true;
                    }
                  ];
                }
                {
                  conditions = [
                    {
                      condition = "template";
                      value_template = "{{ cmd == 'unmute' }}";
                    }
                  ];
                  sequence = [
                    {
                      action = "media_player.volume_mute";
                      target.entity_id = "{{ target_players }}";
                      data.is_volume_muted = false;
                    }
                  ];
                }
              ];
            }
            {
              variables.result = {
                ok = true;
                command = "{{ cmd }}";
                players = "{{ target_players }}";
              };
            }
            {
              stop = "";
              response_variable = "result";
            }
          ];
        };
        zatrzymaj_muzyke = {
          alias = "Zatrzymaj muzykę";
          description = "Pauzuje lub zatrzymuje odtwarzaną muzykę na Spotify / Music Assistant.";
          sequence = [
            {
              action = "script.steruj_muzyka";
              data.command = "pause";
              response_variable = "res";
            }
            {
              stop = "";
              response_variable = "res";
            }
          ];
        };
      };
      # Fast local Polish vacuum intents (0.05s, before LLM fallback). Every
      # cleaning intent sets Zgredek's work mode explicitly: vac + mop by
      # default, vac-only ONLY when "bez mopowania" / "tylko odkurz" is said.
      intent_script = {
        CleanRoomVacMop = {
          # Says what the script found out (sent, scheduled or Zgredek offline).
          speech.text = "{{ action_response.message | default('Wysyłam Zgredka.') }}";
          action = [
            {
              action = "script.sprzataj_dom";
              data = {
                rooms = "{{ area }}";
                without_mop = false;
                delay_minutes = 0;
              };
              response_variable = "r";
            }
            {
              stop = "";
              response_variable = "r";
            }
          ];
        };
        CleanRoomVacOnly = {
          # Says what the script found out (sent, scheduled or Zgredek offline).
          speech.text = "{{ action_response.message | default('Wysyłam Zgredka.') }}";
          action = [
            {
              action = "script.sprzataj_dom";
              data = {
                rooms = "{{ area }}";
                without_mop = true;
                delay_minutes = 0;
              };
              response_variable = "r";
            }
            {
              stop = "";
              response_variable = "r";
            }
          ];
        };
        CleanAllVacMop = {
          # Says what the script found out (sent, scheduled or Zgredek offline).
          speech.text = "{{ action_response.message | default('Wysyłam Zgredka.') }}";
          action = [
            {
              action = "script.sprzataj_dom";
              data = {
                rooms = "";
                exclude_rooms = "";
                without_mop = false;
                delay_minutes = 0;
              };
              response_variable = "r";
            }
            {
              stop = "";
              response_variable = "r";
            }
          ];
        };
        CleanAllVacOnly = {
          # Says what the script found out (sent, scheduled or Zgredek offline).
          speech.text = "{{ action_response.message | default('Wysyłam Zgredka.') }}";
          action = [
            {
              action = "script.sprzataj_dom";
              data = {
                rooms = "";
                exclude_rooms = "";
                without_mop = true;
                delay_minutes = 0;
              };
              response_variable = "r";
            }
            {
              stop = "";
              response_variable = "r";
            }
          ];
        };
        CleanAllExceptVacMop = {
          # Says what the script found out (sent, scheduled or Zgredek offline).
          speech.text = "{{ action_response.message | default('Wysyłam Zgredka.') }}";
          action = [
            {
              action = "script.sprzataj_dom";
              data = {
                rooms = "";
                exclude_rooms = "{{ area }}";
                without_mop = false;
                delay_minutes = 0;
              };
              response_variable = "r";
            }
            {
              stop = "";
              response_variable = "r";
            }
          ];
        };
        CleanAllExceptVacOnly = {
          # Says what the script found out (sent, scheduled or Zgredek offline).
          speech.text = "{{ action_response.message | default('Wysyłam Zgredka.') }}";
          action = [
            {
              action = "script.sprzataj_dom";
              data = {
                rooms = "";
                exclude_rooms = "{{ area }}";
                without_mop = true;
                delay_minutes = 0;
              };
              response_variable = "r";
            }
            {
              stop = "";
              response_variable = "r";
            }
          ];
        };
        VacuumResume = {
          speech.text = "Wznawiam odkurzanie";
          action = {
            action = "vacuum.start";
            target.entity_id = "vacuum.zgredek";
          };
        };
        VacuumPause = {
          speech.text = "Wstrzymano odkurzanie";
          action = {
            action = "vacuum.pause";
            target.entity_id = "vacuum.zgredek";
          };
        };
        VacuumReturnToBase = {
          speech.text = "Odsyłam odkurzacz do bazy";
          action = {
            action = "vacuum.return_to_base";
            target.entity_id = "vacuum.zgredek";
          };
        };
        CancelScheduledCleaning = {
          speech.text = "Anulowano zaplanowane sprzątanie";
          action = {
            action = "script.anuluj_zaplanowane_sprzatanie";
          };
        };
        ClimateSetTempArea = {
          # Says what the script found out (on, or which unit did not answer).
          speech.text = "{% if action_response is defined and action_response.message is defined %}{{ action_response.message }}{% else %}{% set t = temperature | int %}{% set unit = 'stopnie' if (t % 10 in [2, 3, 4] and t not in [12, 13, 14]) else 'stopni' %}Włączam klimatyzację {{ 'w salonie' if room == 'salon' else ('w sypialni' if room == 'sypialnia' else room) }} na {{ t }} {{ unit }}{% endif %}";
          action = [
            {
              action = "script.steruj_klimatyzacja";
              data = {
                mode = "cool";
                room = "{{ room }}";
                temperature = "{{ temperature | int }}";
                delay_minutes = 0;
              };
              response_variable = "r";
            }
            {
              stop = "";
              response_variable = "r";
            }
          ];
        };
        ClimateSetTemp = {
          # Says what the script found out (on, or which unit did not answer).
          speech.text = "{% if action_response is defined and action_response.message is defined %}{{ action_response.message }}{% else %}{% set t = temperature | int %}{% set unit = 'stopnie' if (t % 10 in [2, 3, 4] and t not in [12, 13, 14]) else 'stopni' %}Włączam klimatyzację na {{ t }} {{ unit }}{% endif %}";
          action = [
            {
              action = "script.steruj_klimatyzacja";
              data = {
                mode = "cool";
                temperature = "{{ temperature | int }}";
                delay_minutes = 0;
              };
              response_variable = "r";
            }
            {
              stop = "";
              response_variable = "r";
            }
          ];
        };
        ClimateTurnOnDefaultArea = {
          # Says what the script found out (on, or which unit did not answer).
          speech.text = "{% if action_response is defined and action_response.message is defined %}{{ action_response.message }}{% else %}Włączam nawiew {{ 'w salonie' if room == 'salon' else ('w sypialni' if room == 'sypialnia' else room) }}{% endif %}";
          action = [
            {
              action = "script.steruj_klimatyzacja";
              data = {
                mode = "fan_only";
                room = "{{ room }}";
                delay_minutes = 0;
              };
              response_variable = "r";
            }
            {
              stop = "";
              response_variable = "r";
            }
          ];
        };
        ClimateTurnOnDefault = {
          # Says what the script found out (on, or which unit did not answer).
          speech.text = "{% if action_response is defined and action_response.message is defined %}{{ action_response.message }}{% else %}Włączam nawiew{% endif %}";
          action = [
            {
              action = "script.steruj_klimatyzacja";
              data = {
                mode = "fan_only";
                delay_minutes = 0;
              };
              response_variable = "r";
            }
            {
              stop = "";
              response_variable = "r";
            }
          ];
        };
        ClimateSetModeArea = {
          # Says what the script found out (on, or which unit did not answer).
          speech.text = "{% if action_response is defined and action_response.message is defined %}{{ action_response.message }}{% else %}{% set m = {'fan_only': 'nawiew', 'cool': 'chłodzenie', 'heat': 'grzanie', 'dry': 'osuszanie', 'auto': 'tryb automatyczny'}.get(mode, mode) %}{% set r = {'salon': 'w salonie', 'sypialnia': 'w sypialni'}.get(room, room) %}Włączam {{ m }} {{ r }}{% endif %}";
          action = [
            {
              action = "script.steruj_klimatyzacja";
              data = {
                mode = "{{ mode }}";
                room = "{{ room }}";
                delay_minutes = 0;
              };
              response_variable = "r";
            }
            {
              stop = "";
              response_variable = "r";
            }
          ];
        };
        ClimateTurnOffArea = {
          # Says what the script found out (on, or which unit did not answer).
          speech.text = "{% if action_response is defined and action_response.message is defined %}{{ action_response.message }}{% else %}Wyłączam klimatyzację {{ 'w salonie' if room == 'salon' else ('w sypialni' if room == 'sypialnia' else room) }}{% endif %}";
          action = [
            {
              action = "script.steruj_klimatyzacja";
              data = {
                mode = "off";
                room = "{{ room }}";
                delay_minutes = 0;
              };
              response_variable = "r";
            }
            {
              stop = "";
              response_variable = "r";
            }
          ];
        };
        ClimateSetMode = {
          # Says what the script found out (on, or which unit did not answer).
          speech.text = "{% if action_response is defined and action_response.message is defined %}{{ action_response.message }}{% else %}{% set m = {'fan_only': 'nawiew', 'cool': 'chłodzenie', 'heat': 'grzanie', 'dry': 'osuszanie', 'auto': 'tryb automatyczny'}.get(mode, mode) %}Włączam {{ m }}{% endif %}";
          action = [
            {
              action = "script.steruj_klimatyzacja";
              data = {
                mode = "{{ mode }}";
                delay_minutes = 0;
              };
              response_variable = "r";
            }
            {
              stop = "";
              response_variable = "r";
            }
          ];
        };
        ClimateTurnOff = {
          # Says what the script found out (on, or which unit did not answer).
          speech.text = "{% if action_response is defined and action_response.message is defined %}{{ action_response.message }}{% else %}Wyłączam klimatyzację{% endif %}";
          action = [
            {
              action = "script.steruj_klimatyzacja";
              data = {
                mode = "off";
                delay_minutes = 0;
              };
              response_variable = "r";
            }
            {
              stop = "";
              response_variable = "r";
            }
          ];
        };
        CancelScheduledClimate = {
          speech.text = "Anulowano zaplanowaną klimatyzację";
          action = {
            action = "script.anuluj_zaplanowana_klimatyzacje";
          };
        };
        MediaStopMusic = {
          speech.text = "Zatrzymuję muzykę";
          action = {
            action = "script.steruj_muzyka";
            data.command = "pause";
          };
        };
        MusicNext = {
          speech.text = "Następny utwór";
          action = {
            action = "script.steruj_muzyka";
            data.command = "next";
          };
        };
        MusicPrevious = {
          speech.text = "Poprzedni utwór";
          action = {
            action = "script.steruj_muzyka";
            data.command = "previous";
          };
        };
        MusicResume = {
          speech.text = "Wznawiam muzykę";
          action = {
            action = "script.steruj_muzyka";
            data.command = "play";
          };
        };
        MusicVolumeUp = {
          speech.text = "Podgłaśniam";
          action = {
            action = "script.steruj_muzyka";
            data.command = "volume_up";
          };
        };
        MusicVolumeDown = {
          speech.text = "Ściszam";
          action = {
            action = "script.steruj_muzyka";
            data.command = "volume_down";
          };
        };
        MusicMute = {
          speech.text = "Wyciszam muzykę";
          action = {
            action = "script.steruj_muzyka";
            data.command = "mute";
          };
        };
        MusicUnmute = {
          speech.text = "Odciszam muzykę";
          action = {
            action = "script.steruj_muzyka";
            data.command = "unmute";
          };
        };
      };
    };
  };
  systemd.tmpfiles.settings.home-assistant =
    let
      hassDir = config.services.home-assistant.configDir;
      vacuumCustomSentences = pkgs.writeText "ha-custom-sentences-pl-vacuum.yaml" ''
        language: "pl"
        intents:
          CleanRoomVacOnly:
            data:
              - sentences:
                  - "[zacznij|zacząć] (odkurzać|odkurzaj|odkurz|odkóż|poodkurzaj|poodkurzać|sprzątać|sprzątaj|posprzątaj|sprzątnij|wyczyść) [w|na] {area} (bez mopowania|bez mopa|samo odkurzanie|na sucho)"
                  - "(tylko odkurz|tylko poodkurzaj|tylko odkurzaj) [w|na] {area}"
                  - "(włącz|uruchom|puść|wyślij) odkurzacz (w|na|do) {area} (bez mopowania|bez mopa|na sucho)"
          CleanRoomVacMop:
            data:
              - sentences:
                  - "[zacznij|zacząć] (odkurzać|odkurzaj|odkurz|odkóż|poodkurzaj|poodkurzać|sprzątać|sprzątaj|posprzątaj|sprzątnij|wyczyść|umyj) [w|na] {area} [z mopowaniem|z mopem]"
                  - "(włącz|uruchom|puść|wyślij) odkurzacz (w|na|do) {area} [z mopowaniem|z mopem]"
                  - "odkurzacz (w|na|do) {area} [z mopowaniem|z mopem]"
          CleanAllExceptVacOnly:
            data:
              - sentences:
                  - "[zacznij|zacząć] (odkurzać|odkurzaj|odkurz|odkóż|poodkurzaj|poodkurzać|sprzątać|sprzątaj|posprzątaj|sprzątnij|wyczyść) (cały dom|całe mieszkanie|wszędzie) (bez|oprócz) {area} (bez mopowania|bez mopa|na sucho)"
                  - "(tylko odkurz|tylko poodkurzaj) (cały dom|całe mieszkanie|wszędzie) (bez|oprócz) {area}"
          CleanAllExceptVacMop:
            data:
              - sentences:
                  - "[zacznij|zacząć] (odkurzać|odkurzaj|odkurz|odkóż|poodkurzaj|poodkurzać|sprzątać|sprzątaj|posprzątaj|sprzątnij|wyczyść|umyj) (cały dom|całe mieszkanie|wszędzie) (bez|oprócz) {area} [z mopowaniem|z mopem]"
          CleanAllVacOnly:
            data:
              - sentences:
                  - "[zacznij|zacząć] (odkurzać|odkurzaj|odkurz|odkóż|poodkurzaj|poodkurzać|sprzątać|sprzątaj|posprzątaj|sprzątnij|wyczyść) [cały dom|całe mieszkanie|wszędzie] (bez mopowania|bez mopa|samo odkurzanie|na sucho)"
                  - "(tylko odkurz|tylko poodkurzaj) [cały dom|całe mieszkanie|wszędzie]"
          CleanAllVacMop:
            data:
              - sentences:
                  - "(zacznij|zacząć) (odkurzać|poodkurzać|sprzątać) [cały dom|całe mieszkanie|wszędzie] [z mopowaniem|z mopem]"
                  - "(odkurz|odkóż|poodkurzaj|posprzątaj|wyczyść|umyj) [cały dom|całe mieszkanie|wszędzie] [z mopowaniem|z mopem]"
                  - "(włącz|uruchom|puść) odkurzacz [z mopowaniem|z mopem]"
          VacuumResume:
            data:
              - sentences:
                  - "(wznów|kontynuuj) (odkurzanie|sprzątanie)"
          VacuumPause:
            data:
              - sentences:
                  - "(zatrzymaj|wstrzymaj|stop|pauza) odkurzacz"
                  - "(przestań|zatrzymaj|wstrzymaj) (odkurzać|odkurzanie|sprzątać|sprzątanie)"
          VacuumReturnToBase:
            data:
              - sentences:
                  - "(wróć|wróci|wracaj|zawróć) (do bazy|do stacji)"
                  - "(odeślij|wyślij) odkurzacz (do bazy|do stacji)"
                  - "odkurzacz (wróć|wróci|wracaj|do bazy|do stacji)"
                  - "(zakończ|skończ) (odkurzanie|sprzątanie)"
          CancelScheduledCleaning:
            data:
              - sentences:
                  - "(anuluj|odwołaj) [zaplanowane] (sprzątanie|odkurzanie)"
      '';
      climateCustomSentences = pkgs.writeText "ha-custom-sentences-pl-climate.yaml" ''
        language: "pl"
        lists:
          climate_mode:
            values:
              - in: "(wietrzenie|wentylacja|wentylację|wentylacje|nawiew|wentylator)"
                out: "fan_only"
              - in: "(chłodzenie|chlodzenie)"
                out: "cool"
              - in: "(grzanie|ogrzewanie)"
                out: "heat"
              - in: "(osuszanie)"
                out: "dry"
              - in: "(auto|automatyczny)"
                out: "auto"
          climate_room:
            values:
              - in: "(salon|salonie|salonu)"
                out: "salon"
              - in: "(sypialnia|sypialni|sypialnię|sypialnie|pokój kota|pokoju kota|pokoj kota)"
                out: "sypialnia"
          climate_temp:
            range:
              type: "number"
              from: 16
              to: 30
        intents:
          ClimateSetTempArea:
            data:
              - sentences:
                  - "(włącz|wlacz|ustaw|uruchom|przełącz|przelacz) (klimatyzację|klimatyzacje|klimatyzacja|klimę|klime) (w|na) {climate_room:room} na {climate_temp:temperature} [stopni|stopnie|stopnia|stopień|stopien|°c|c]"
                  - "(włącz|wlacz|ustaw|uruchom|przełącz|przelacz) (klimatyzację|klimatyzacje|klimatyzacja|klimę|klime) na {climate_temp:temperature} [stopni|stopnie|stopnia|stopień|stopien|°c|c] (w|na) {climate_room:room}"
                  - "(ustaw|zmień|zmien) temperaturę (w|na) {climate_room:room} na {climate_temp:temperature} [stopni|stopnie|stopnia|stopień|stopien|°c|c]"
          ClimateSetTemp:
            data:
              - sentences:
                  - "(włącz|wlacz|ustaw|uruchom|przełącz|przelacz) (klimatyzację|klimatyzacje|klimatyzacja|klimę|klime) na {climate_temp:temperature} [stopni|stopnie|stopnia|stopień|stopien|°c|c]"
          ClimateSetModeArea:
            data:
              - sentences:
                  - "(włącz|wlacz|ustaw|uruchom|przełącz|przelacz) [klimatyzację|klimatyzacje|klimatyzacja|klimę|klime] [na] {climate_mode:mode} (w|na) {climate_room:room}"
                  - "(włącz|wlacz|ustaw|uruchom|przełącz|przelacz) (klimatyzację|klimatyzacje|klimatyzacja|klimę|klime) (w|na) {climate_room:room} [na] {climate_mode:mode}"
          ClimateTurnOnDefaultArea:
            data:
              - sentences:
                  - "(włącz|wlacz|uruchom) (klimatyzację|klimatyzacje|klimatyzacja|klimę|klime) (w|na) {climate_room:room}"
          ClimateTurnOffArea:
            data:
              - sentences:
                  - "(wyłącz|wylacz|zatrzymaj) (klimatyzację|klimatyzacje|klimatyzacja|klimę|klime|nawiew|wietrzenie|chłodzenie|grzanie) (w|na) {climate_room:room}"
          ClimateSetMode:
            data:
              - sentences:
                  - "(włącz|wlacz|ustaw|uruchom|przełącz|przelacz) [klimatyzację|klimatyzacje|klimatyzacja|klimę|klime] [na] {climate_mode:mode}"
          ClimateTurnOnDefault:
            data:
              - sentences:
                  - "(włącz|wlacz|uruchom) (klimatyzację|klimatyzacje|klimatyzacja|klimę|klime)"
          ClimateTurnOff:
            data:
              - sentences:
                  - "(wyłącz|wylacz|zatrzymaj) (klimatyzację|klimatyzacje|klimatyzacja|klimę|klime|nawiew|wietrzenie|chłodzenie|grzanie)"
          CancelScheduledClimate:
            data:
              - sentences:
                  - "(anuluj|odwołaj) [zaplanowaną|zaplanowana] (klimatyzację|klimatyzacje|klimę|klime|nawiew)"
          MediaStopMusic:
            data:
              - sentences:
                  - "(wyłącz|wylacz|zatrzymaj|zapauzuj|stop) (muzykę|muzyke|spotify)"
                  - "(pauza|zapauzuj)"
      '';
      musicCustomSentences = pkgs.writeText "ha-custom-sentences-pl-music.yaml" ''
        language: "pl"
        intents:
          MusicNext:
            data:
              - sentences:
                  - "(następna|nastepna|kolejna) piosenka"
                  - "(następny|nastepny|kolejny) (utwór|utwor|kawałek|kawalek)"
                  - "(pomiń|pomin|przełącz|przelacz) [tę|te|tą|ta] (piosenkę|piosenke|utwór|utwor|kawałek|kawalek)"
                  - "(pomiń|pomin|skip)"
          MusicPrevious:
            data:
              - sentences:
                  - "(poprzednia|poprzednią) piosenka"
                  - "(poprzedni) (utwór|utwor|kawałek|kawalek)"
                  - "(cofnij|wróć do poprzedniej|wroc do poprzedniej) (piosenkę|piosenke|piosenki|utwór|utwor|kawałek|kawalek)"
          MusicResume:
            data:
              - sentences:
                  - "(wznów|wznow|odtwarzaj dalej|graj dalej|puść dalej|pusc dalej) [muzykę|muzyke|spotify|odtwarzanie]"
          MusicVolumeUp:
            data:
              - sentences:
                  - "[zrób|zrob|trochę|troche] (głośniej|glosniej|podgłośnij|podglosnij|podgłoś|podglos) [muzykę|muzyke]"
          MusicVolumeDown:
            data:
              - sentences:
                  - "[zrób|zrob|trochę|troche] (ciszej|ścisz|scisz|przycisz) [muzykę|muzyke]"
          MusicMute:
            data:
              - sentences:
                  - "(wycisz) [muzykę|muzyke]"
          MusicUnmute:
            data:
              - sentences:
                  - "(odcisz) [muzykę|muzyke]"
      '';
    in
    lib.genAttrs
      (map (name: "${hassDir}/${name}.yaml") [
        "automations"
        "scenes"
        "scripts"
      ])
      (_: {
        f = {
          mode = "0644";
          user = "hass";
          group = "hass";
        };
      })
    // lib.genAttrs
      [
        "${hassDir}/custom_sentences"
        "${hassDir}/custom_sentences/pl"
      ]
      (_: {
        d = {
          mode = "0755";
          user = "hass";
          group = "hass";
        };
      })
    // {
      "${hassDir}/custom_sentences/pl/vacuum.yaml"."L+".argument = "${vacuumCustomSentences}";
      "${hassDir}/custom_sentences/pl/climate.yaml"."L+".argument = "${climateCustomSentences}";
      "${hassDir}/custom_sentences/pl/music.yaml"."L+".argument = "${musicCustomSentences}";
    };

  # Music Assistant: music server & Spotify bridge for Home Assistant, at
  # http://music.laptop.local. Runs the official upstream container image so it
  # stays current with Spotify's playback auth (dedicated librespot pairing &
  # Spotify Soloist) and includes Music Assistant's official bundled app vars,
  # built-in Snapserver, AirPlay, Chromecast, and DLNA without Nix patches.
  # Weekly container-updates keeps it up to date automatically.
  virtualisation.oci-containers.containers.music-assistant = {
    image = "ghcr.io/music-assistant/server:latest";
    networks = [ "host" ];
    volumes = [ "/var/lib/music-assistant-data:/data" ];
    environment = {
      TZ = "Europe/Warsaw";
      LOG_LEVEL = "info";
    };
    extraOptions = [
      "--cap-add=SYS_ADMIN"
      "--cap-add=DAC_READ_SEARCH"
    ];
  };
  systemd.tmpfiles.settings.music-assistant-data = {
    "/var/lib/music-assistant-data".d.mode = "0700";
  };
  systemd.services.music-assistant-migrate = {
    description = "Migrate existing Music Assistant config/tokens into container data directory";
    requiredBy = [ "docker-music-assistant.service" ];
    before = [ "docker-music-assistant.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      mkdir -p /var/lib/music-assistant-data
      chmod 0700 /var/lib/music-assistant-data
      if [ ! -f /var/lib/music-assistant-data/settings.json ] && [ -f /var/lib/private/music-assistant/settings.json ]; then
        cp -a /var/lib/private/music-assistant/. /var/lib/music-assistant-data/
        chown -R 0:0 /var/lib/music-assistant-data
      fi
    '';
  };
  systemd.services.snapclient = {
    description = "Snapcast client playing Music Assistant audio on the laptop speakers";
    wantedBy = [ "multi-user.target" ];
    wants = [
      "user@1000.service"
      "docker-music-assistant.service"
    ];
    after = [
      "user@1000.service"
      "docker-music-assistant.service"
      "pawel-audio-group-refresh.service"
    ];
    serviceConfig = {
      User = "pawel";
      Group = "users";
      SupplementaryGroups = [ "audio" ];
      Environment = "XDG_RUNTIME_DIR=/run/user/1000";
      ExecStart = "${pkgs.snapcast}/bin/snapclient --player pipewire --hostID laptop-speakers --logfilter *:warning tcp://127.0.0.1:1704";
      Restart = "always";
      RestartSec = 5;
    };
  };

  # Local voice assistant for Home Assistant, running entirely on the laptop
  # with no cloud services: wyoming-bob-wake listens for the Polish wake
  # word ("Hej Bob") using Silero VAD (<1% CPU when quiet) + Polish
  # faster-whisper tiny-int8 (~0.45s on speech, auto-normalized for far-field
  # male & female Polish voices), wyoming-satellite records from the laptop's
  # microphone and plays replies through its speakers, faster-whisper small-int8
  # transcribes full Polish commands, and Piper speaks replies back. All four
  # listen on 127.0.0.1 only, so nothing is exposed on the Wi-Fi.
  #
  # Polish Piper voices: pl_PL-gosia-medium, pl_PL-darkman-medium,
  # pl_PL-mc_speech-medium.
  systemd.services.wyoming-bob-wake =
    let
      pythonEnv = pkgs.python3.withPackages (ps: with ps; [
        faster-whisper
        pysilero-vad
        wyoming
        numpy
      ]);
      serverScript = pkgs.writeText "wyoming-bob-wake.py" ''
        import argparse
        import asyncio
        import collections
        import logging
        import re
        import time
        from functools import partial

        import numpy as np
        from faster_whisper import WhisperModel
        from pysilero_vad import SileroVoiceActivityDetector
        from wyoming.audio import AudioChunk, AudioChunkConverter, AudioStart, AudioStop
        from wyoming.event import Event
        from wyoming.info import Attribution, Describe, Info, WakeModel, WakeProgram
        from wyoming.server import AsyncEventHandler, AsyncServer
        from wyoming.wake import Detect, Detection, NotDetected

        _LOGGER = logging.getLogger("wyoming-bob-wake")

        WAKE_RE = re.compile(
            r"(?:\b(?:hej|hey|ej|haj|he|ok(?:ej|ey|ay|aj)?|o\s*k[ae]j)\b[\s,.:;!?-]{0,6}\b"
            r"(?:bob|bób|bobie|boba|bobu|bop|pop|pob|bobb\w*)\b"
            r"|\b(?:hej|hey)(?:bob|bób)\b)",
            re.IGNORECASE,
        )
        PROMPT = "Hej Bob, poodkurzaj, klimatyzacja, komputer, kuchnia, salon, sypialnia."
        SAMPLE_RATE = 16000
        VAD_CHUNK_BYTES = 1024  # 512 samples (32 ms) at 16 kHz int16 mono


        class WhisperWakeEventHandler(AsyncEventHandler):
            def __init__(self, model, model_lock, wake_name, wake_phrase, refractory_seconds, *args, **kwargs):
                super().__init__(*args, **kwargs)
                self.model = model
                self.model_lock = model_lock
                self.wake_name = wake_name
                self.wake_phrase = wake_phrase
                self.refractory_seconds = refractory_seconds
                self.converter = AudioChunkConverter(rate=SAMPLE_RATE, width=2, channels=1)
                self.vad = SileroVoiceActivityDetector()
                self.pcm_remainder = bytearray()
                self.pre_roll = collections.deque(maxlen=14)  # ~450 ms before speech
                self.speech_buf = bytearray()
                self.in_speech = False
                self.speech_onset_frames = 0
                self.silence_frames = 0
                self.frames_since_check = 0
                self.audio_timestamp = 0
                self.detected = False
                self.last_detected = 0.0
                self._check_task = None
                self._pending_audio = None
                self._write_lock = asyncio.Lock()

            async def _safe_write_event(self, event: Event) -> None:
                async with self._write_lock:
                    await self.write_event(event)

            async def disconnect(self) -> None:
                self._pending_audio = None
                if self._check_task is not None and not self._check_task.done():
                    self._check_task.cancel()
                    try:
                        await self._check_task
                    except asyncio.CancelledError:
                        pass
                await super().disconnect()

            def _reset_buffers(self):
                self.pcm_remainder.clear()
                self.pre_roll.clear()
                self.speech_buf.clear()
                self.in_speech = False
                self.speech_onset_frames = 0
                self.silence_frames = 0
                self.frames_since_check = 0
                self._pending_audio = None
                self.vad.reset()

            def _transcribe_sync(self, raw_pcm: bytes) -> str:
                samples = np.frombuffer(raw_pcm, dtype=np.int16).astype(np.float32) / 32768.0
                if len(samples) < SAMPLE_RATE // 3:
                    return ""
                peak = float(np.max(np.abs(samples)))
                rms = float(np.sqrt(np.mean(samples * samples)))
                if peak < 0.004 or rms < 0.002:
                    return ""
                # Normalize quiet far-field microphone audio before Whisper.
                samples = samples * min(0.8 / peak, 25.0)
                pad = np.zeros(SAMPLE_RATE // 4, dtype=np.float32)
                padded = np.concatenate([pad, samples, pad])
                segs, _ = self.model.transcribe(
                    padded,
                    language="pl",
                    beam_size=1,
                    best_of=1,
                    initial_prompt=PROMPT,
                    condition_on_previous_text=False,
                    vad_filter=False,
                )
                return " ".join(s.text for s in segs).strip()

            async def _check_buffer(self, raw_pcm: bytes) -> bool:
                if self.detected or (time.monotonic() - self.last_detected < self.refractory_seconds):
                    return False
                async with self.model_lock:
                    if self.detected or (time.monotonic() - self.last_detected < self.refractory_seconds):
                        return False
                    text = await asyncio.to_thread(self._transcribe_sync, raw_pcm)
                if not text:
                    return False
                _LOGGER.info("Heard speech: %r", text)
                if WAKE_RE.search(text):
                    self.last_detected = time.monotonic()
                    self.detected = True
                    _LOGGER.info("Detected wake word %s in %r", self.wake_name, text)
                    await self._safe_write_event(
                        Detection(name=self.wake_name, timestamp=self.audio_timestamp).event()
                    )
                    self._reset_buffers()
                    return True
                return False

            def _enqueue_check(self, raw_pcm: bytes) -> None:
                # Run Whisper in a single background task so handle_event never
                # blocks Describe polls (avoids wyoming-satellite info timeouts)
                # or builds a multi-second audio queue during long speech.
                self._pending_audio = raw_pcm
                if self._check_task is None or self._check_task.done():
                    self._check_task = asyncio.create_task(self._drain_checks())

            async def _drain_checks(self) -> None:
                try:
                    while self._pending_audio is not None and not self.detected:
                        buf = self._pending_audio
                        self._pending_audio = None
                        await self._check_buffer(buf)
                except asyncio.CancelledError:
                    pass
                except Exception:
                    _LOGGER.exception("Wake-word transcription task failed")

            async def _process_frame(self, frame: bytes):
                prob = self.vad.process_chunk(frame)
                is_speech = prob >= 0.45

                if not self.in_speech:
                    self.pre_roll.append(frame)
                    if is_speech:
                        self.speech_onset_frames += 1
                        # Require 3 consecutive speech frames (~96 ms) so brief
                        # fan/room clicks do not spin up Whisper on silence.
                        if self.speech_onset_frames >= 3:
                            self.in_speech = True
                            self.speech_onset_frames = 0
                            self.silence_frames = 0
                            self.frames_since_check = 0
                            self.speech_buf.clear()
                            for old in self.pre_roll:
                                self.speech_buf.extend(old)
                    else:
                        self.speech_onset_frames = 0
                    return

                self.speech_buf.extend(frame)
                self.frames_since_check += 1
                if is_speech:
                    self.silence_frames = 0
                else:
                    self.silence_frames += 1

                # Keep at most the most recent 2.6 s in the sliding buffer.
                max_bytes = int(SAMPLE_RATE * 2 * 2.6)
                if len(self.speech_buf) > max_bytes:
                    del self.speech_buf[: len(self.speech_buf) - max_bytes]

                # Speaker paused for >= 350 ms after >= 450 ms of speech -> check & reset.
                if self.silence_frames >= 11:
                    if len(self.speech_buf) >= int(SAMPLE_RATE * 2 * 0.45):
                        audio_copy = bytes(self.speech_buf)
                        self.speech_buf.clear()
                        self.in_speech = False
                        self.silence_frames = 0
                        self.frames_since_check = 0
                        self._enqueue_check(audio_copy)
                    else:
                        self.speech_buf.clear()
                        self.in_speech = False
                        self.silence_frames = 0
                        self.frames_since_check = 0
                # Long continuous speech ("Hej Bob, poodkurzaj...") -> check every ~1.2 s.
                elif self.frames_since_check >= 38 and len(self.speech_buf) >= int(SAMPLE_RATE * 2 * 1.4):
                    self.frames_since_check = 0
                    self._enqueue_check(bytes(self.speech_buf))

            async def handle_event(self, event: Event) -> bool:
                if Describe.is_type(event.type):
                    info = Info(
                        wake=[
                            WakeProgram(
                                name="bob-wake",
                                description="Polish wake-word detection (Silero VAD + faster-whisper tiny)",
                                attribution=Attribution(
                                    name="SYSTRAN / snakers4",
                                    url="https://github.com/SYSTRAN/faster-whisper",
                                ),
                                installed=True,
                                version="1.0.0",
                                models=[
                                    WakeModel(
                                        name=self.wake_name,
                                        description=self.wake_phrase,
                                        phrase=self.wake_phrase,
                                        attribution=Attribution(
                                            name="SYSTRAN",
                                            url="https://github.com/SYSTRAN/faster-whisper",
                                        ),
                                        installed=True,
                                        languages=["pl"],
                                        version="1.0.0",
                                    )
                                ],
                            )
                        ]
                    )
                    await self._safe_write_event(info.event())
                    return True

                if Detect.is_type(event.type):
                    self._reset_buffers()
                    self.detected = False
                    return True

                if AudioStart.is_type(event.type):
                    self._reset_buffers()
                    self.audio_timestamp = 0
                    self.detected = False
                    return True

                if AudioChunk.is_type(event.type):
                    chunk = self.converter.convert(AudioChunk.from_event(event))
                    self.audio_timestamp = chunk.timestamp or self.audio_timestamp
                    if chunk.audio:
                        self.pcm_remainder.extend(chunk.audio)
                        while len(self.pcm_remainder) >= VAD_CHUNK_BYTES:
                            frame = bytes(self.pcm_remainder[:VAD_CHUNK_BYTES])
                            del self.pcm_remainder[:VAD_CHUNK_BYTES]
                            await self._process_frame(frame)
                    return True

                if AudioStop.is_type(event.type):
                    if self._check_task is not None and not self._check_task.done():
                        await self._check_task
                    if not self.detected and len(self.speech_buf) >= int(SAMPLE_RATE * 2 * 0.4):
                        await self._check_buffer(bytes(self.speech_buf))
                    if not self.detected:
                        await self._safe_write_event(NotDetected().event())
                    self._reset_buffers()
                    self.detected = False
                    return True

                return True


        async def main():
            parser = argparse.ArgumentParser()
            parser.add_argument("--uri", required=True)
            parser.add_argument("--data-dir", required=True)
            parser.add_argument("--wake-word-name", default="hej_bob")
            parser.add_argument("--wake-word-phrase", default="Hej Bob")
            parser.add_argument("--refractory-seconds", type=float, default=2.5)
            args = parser.parse_args()

            logging.basicConfig(level=logging.INFO, format="%(levelname)s:%(name)s:%(message)s")
            logging.getLogger("faster_whisper").setLevel(logging.WARNING)
            model = WhisperModel(
                "tiny",
                device="cpu",
                compute_type="int8",
                cpu_threads=4,
                download_root=args.data_dir,
            )
            model_lock = asyncio.Lock()
            server = AsyncServer.from_uri(args.uri)
            _LOGGER.info("Ready (%s at %s)", args.wake_word_phrase, args.uri)
            await server.run(
                partial(
                    WhisperWakeEventHandler,
                    model,
                    model_lock,
                    args.wake_word_name,
                    args.wake_word_phrase,
                    args.refractory_seconds,
                )
            )


        if __name__ == "__main__":
            asyncio.run(main())
      '';
    in
    {
      description = "Wyoming Polish wake-word server (Silero VAD + faster-whisper tiny: Hej Bob)";
      wantedBy = [ "multi-user.target" ];
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
      environment = {
        HF_HOME = "/tmp";
        # pysilero-vad uses ggml-cpu linked against libgomp; passive wait avoids
        # GNU OpenMP busy-spinning ~40-120% CPU between 32 ms VAD frames.
        OMP_WAIT_POLICY = "PASSIVE";
        GOMP_SPINCOUNT = "0";
      };
      serviceConfig = {
        DynamicUser = true;
        User = "wyoming-bob-wake";
        StateDirectory = [ "wyoming/bob-wake" ];
        ExecStart = lib.escapeShellArgs [
          "${pythonEnv}/bin/python3"
          "${serverScript}"
          "--uri"
          "tcp://127.0.0.1:10400"
          "--data-dir"
          "/var/lib/wyoming/bob-wake"
          "--wake-word-name"
          "hej_bob"
          "--wake-word-phrase"
          "Hej Bob"
        ];
        Restart = "always";
        RestartSec = 5;
        CapabilityBoundingSet = "";
        DevicePolicy = "closed";
        LockPersonality = true;
        MemoryDenyWriteExecute = false; # onnxruntime / ggml
        PrivateDevices = true;
        PrivateUsers = true;
        ProtectHome = true;
        ProtectHostname = true;
        ProtectKernelLogs = true;
        ProtectKernelModules = true;
        ProtectKernelTunables = true;
        ProtectControlGroups = true;
        ProtectProc = "invisible";
        ProcSubset = "all";
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
          "AF_UNIX"
        ];
        RestrictNamespaces = true;
        RestrictRealtime = true;
        SystemCallArchitectures = "native";
        SystemCallFilter = [
          "@system-service"
          "~@privileged"
        ];
        UMask = "0077";
      };
    };
  services.wyoming.faster-whisper.servers.default = {
    enable = true;
    uri = "tcp://127.0.0.1:10300";
    sttLibrary = "faster-whisper";
    model = "small-int8";
    language = "pl";
    beamSize = 2;
    initialPrompt = "Hej Bob, poodkurzaj, posprzątaj, odkurz, bez mopowania, cały dom, bez sypialni, mój pokój, biuro, łazienka, kuchnia, salon, przedpokój, pokój kota, włącz klimatyzację, klimatyzacja, klima, wietrzenie, wentylacja, nawiew, chłodzenie, grzanie, osuszanie, stopni, za 5 minut, za godzinę, zatrzymaj odkurzacz, wróć do bazy, włącz jazz na Spotify, następna piosenka, poprzednia piosenka, głośniej, ciszej, pauza, wznów muzykę, na Macu, na telewizorze, na iPhonie, na laptopie, playlista, muzyka.";
    zeroconf = {
      enable = true;
      name = "faster-whisper";
    };
    extraArgs = [
      "--cpu-threads"
      "6"
      "--vad-filter"
    ];
  };
  services.wyoming.piper.servers.default = {
    enable = true;
    uri = "tcp://127.0.0.1:10200";
    voice = "pl_PL-gosia-medium";
    zeroconf = {
      enable = true;
      name = "piper";
    };
  };
  services.wyoming.satellite = {
    enable = true;
    # Patch WakeStreamingSatellite to (1) wait for TTS playback / Error / timeout
    # before re-arming wake-word detection (avoiding HA's mid-pipeline cancel
    # race and speaker self-triggers), and (2) reset the server connection if
    # audio streaming ever stalls for >25s without a transcript.
    package =
      let
        patchScript = pkgs.writeText "patch-wyoming-satellite.py" ''
          from pathlib import Path

          path = Path("wyoming_satellite/satellite.py")
          src = path.read_text()

          replacements = [
              (
                  "        super().__init__(settings)\n"
                  "        self.is_streaming = False\n"
                  "\n"
                  "        # Timestamp in the future",
                  "        super().__init__(settings)\n"
                  "        self.is_streaming = False\n"
                  "        self._streaming_started: Optional[float] = None\n"
                  "        self._awaiting_response: bool = False\n"
                  "        self._response_timeout_task: Optional[asyncio.Task] = None\n"
                  "\n"
                  "        # Timestamp in the future",
              ),
              (
                  "    async def event_from_server(self, event: Event) -> None:\n"
                  "        # Only check event types once\n"
                  "        is_run_satellite = False\n"
                  "        is_pause_satellite = False\n"
                  "        is_transcript = False\n"
                  "        is_error = False\n"
                  "\n"
                  "        if RunSatellite.is_type(event.type):\n"
                  "            is_run_satellite = True\n"
                  "            self._is_paused = False\n"
                  "\n"
                  "        elif PauseSatellite.is_type(event.type):\n"
                  "            is_pause_satellite = True\n"
                  "        elif Transcript.is_type(event.type):\n"
                  "            is_transcript = True\n"
                  "        elif Error.is_type(event.type):\n"
                  "            is_error = True\n"
                  "\n"
                  "        if is_transcript or is_pause_satellite:\n"
                  "            # Stop streaming before event_from_server is called because it will\n"
                  "            # play the \"done\" WAV.\n"
                  "            self.is_streaming = False\n"
                  "\n"
                  "            # Stop debug recording (stt)\n"
                  "            if self.stt_audio_writer is not None:\n"
                  "                self.stt_audio_writer.stop()\n"
                  "\n"
                  "        await super().event_from_server(event)\n"
                  "\n"
                  "        if is_run_satellite or is_transcript or is_error or is_pause_satellite:\n"
                  "            # Stop streaming\n"
                  "            self.is_streaming = False\n"
                  "\n"
                  "            if is_pause_satellite:\n"
                  "                self._is_paused = True\n"
                  "                _LOGGER.debug(\"Satellite is paused\")\n"
                  "            else:\n"
                  "                # Go back to wake word detection\n"
                  "                await self.trigger_streaming_stop()\n"
                  "\n"
                  "                # It's possible to be paused in the middle of streaming\n"
                  "                if not self._is_paused:\n"
                  "                    await self._send_wake_detect()\n"
                  "                    _LOGGER.info(\"Waiting for wake word\")\n"
                  "\n"
                  "                    # Start debug recording (wake)\n"
                  "                    self._debug_recording_timestamp = time.monotonic_ns()\n"
                  "                    if self.wake_audio_writer is not None:\n"
                  "                        self.wake_audio_writer.start(\n"
                  "                            timestamp=self._debug_recording_timestamp\n"
                  "                        )\n"
                  "\n"
                  "    async def trigger_server_disonnected(self) -> None:\n"
                  "        await super().trigger_server_disonnected()\n"
                  "\n"
                  "        self.is_streaming = False\n"
                  "\n"
                  "        # Stop debug recording (stt)\n"
                  "        if self.stt_audio_writer is not None:\n"
                  "            self.stt_audio_writer.stop()\n"
                  "\n"
                  "        await self.trigger_streaming_stop()\n",
                  "    def _cancel_response_timeout(self) -> None:\n"
                  "        task = self._response_timeout_task\n"
                  "        self._response_timeout_task = None\n"
                  "        if (task is not None) and (task is not asyncio.current_task()):\n"
                  "            task.cancel()\n"
                  "\n"
                  "    async def _resume_wake_detect(self) -> None:\n"
                  "        self._cancel_response_timeout()\n"
                  "        self._awaiting_response = False\n"
                  "        if (not self._is_paused) and (not self.is_streaming) and (self.server_id is not None):\n"
                  "            await self._send_wake_detect()\n"
                  "            _LOGGER.info(\"Waiting for wake word\")\n"
                  "\n"
                  "            # Start debug recording (wake)\n"
                  "            self._debug_recording_timestamp = time.monotonic_ns()\n"
                  "            if self.wake_audio_writer is not None:\n"
                  "                self.wake_audio_writer.start(\n"
                  "                    timestamp=self._debug_recording_timestamp\n"
                  "                )\n"
                  "\n"
                  "    def _schedule_response_timeout(self, seconds: float) -> None:\n"
                  "        self._cancel_response_timeout()\n"
                  "\n"
                  "        async def _timeout() -> None:\n"
                  "            try:\n"
                  "                await asyncio.sleep(seconds)\n"
                  "                if self._awaiting_response:\n"
                  "                    _LOGGER.warning(\n"
                  "                        \"Timed out waiting %.0fs for TTS response; resuming wake word\",\n"
                  "                        seconds,\n"
                  "                    )\n"
                  "                    await self._resume_wake_detect()\n"
                  "            except asyncio.CancelledError:\n"
                  "                pass\n"
                  "\n"
                  "        self._response_timeout_task = asyncio.create_task(\n"
                  "            _timeout(), name=\"wake_response_timeout\"\n"
                  "        )\n"
                  "\n"
                  "    async def trigger_played(self) -> None:\n"
                  "        await super().trigger_played()\n"
                  "        if self._awaiting_response:\n"
                  "            # Let speaker echo settle before re-arming wake-word detection.\n"
                  "            await asyncio.sleep(0.3)\n"
                  "            if self._awaiting_response:\n"
                  "                await self._resume_wake_detect()\n"
                  "\n"
                  "    async def event_from_server(self, event: Event) -> None:\n"
                  "        # Only check event types once\n"
                  "        is_run_satellite = False\n"
                  "        is_pause_satellite = False\n"
                  "        is_transcript = False\n"
                  "        is_error = False\n"
                  "        is_synthesize = False\n"
                  "\n"
                  "        if RunSatellite.is_type(event.type):\n"
                  "            is_run_satellite = True\n"
                  "            self._is_paused = False\n"
                  "\n"
                  "        elif PauseSatellite.is_type(event.type):\n"
                  "            is_pause_satellite = True\n"
                  "        elif Transcript.is_type(event.type):\n"
                  "            is_transcript = True\n"
                  "        elif Error.is_type(event.type):\n"
                  "            is_error = True\n"
                  "        elif Synthesize.is_type(event.type):\n"
                  "            is_synthesize = True\n"
                  "\n"
                  "        if is_transcript or is_pause_satellite:\n"
                  "            # Stop streaming before event_from_server is called because it will\n"
                  "            # play the \"done\" WAV.\n"
                  "            self.is_streaming = False\n"
                  "            self._streaming_started = None\n"
                  "\n"
                  "            # Stop debug recording (stt)\n"
                  "            if self.stt_audio_writer is not None:\n"
                  "                self.stt_audio_writer.stop()\n"
                  "\n"
                  "        await super().event_from_server(event)\n"
                  "\n"
                  "        if is_synthesize and self._awaiting_response:\n"
                  "            self._schedule_response_timeout(45.0)\n"
                  "\n"
                  "        if is_run_satellite or is_transcript or is_error or is_pause_satellite:\n"
                  "            # Stop streaming\n"
                  "            self.is_streaming = False\n"
                  "            self._streaming_started = None\n"
                  "\n"
                  "            if is_pause_satellite:\n"
                  "                self._is_paused = True\n"
                  "                self._cancel_response_timeout()\n"
                  "                self._awaiting_response = False\n"
                  "                _LOGGER.debug(\"Satellite is paused\")\n"
                  "            elif is_transcript and self.settings.snd.enabled:\n"
                  "                await self.trigger_streaming_stop()\n"
                  "                if not self._is_paused:\n"
                  "                    self._awaiting_response = True\n"
                  "                    self._schedule_response_timeout(25.0)\n"
                  "            else:\n"
                  "                await self.trigger_streaming_stop()\n"
                  "                await self._resume_wake_detect()\n"
                  "\n"
                  "    async def trigger_server_disonnected(self) -> None:\n"
                  "        await super().trigger_server_disonnected()\n"
                  "\n"
                  "        self.is_streaming = False\n"
                  "        self._streaming_started = None\n"
                  "        self._cancel_response_timeout()\n"
                  "        self._awaiting_response = False\n"
                  "\n"
                  "        # Stop debug recording (stt)\n"
                  "        if self.stt_audio_writer is not None:\n"
                  "            self.stt_audio_writer.stop()\n"
                  "\n"
                  "        await self.trigger_streaming_stop()\n",
              ),
              (
                  "        if self.is_streaming:\n"
                  "            # Forward to server\n"
                  "            await self.event_to_server(event)\n"
                  "        else:\n"
                  "            # Forward to wake word service\n"
                  "            await self.event_to_wake(event)\n",
                  "        if self.is_streaming:\n"
                  "            if (self._streaming_started is not None) and (\n"
                  "                (time.monotonic() - self._streaming_started) > 25.0\n"
                  "            ):\n"
                  "                _LOGGER.warning(\n"
                  "                    \"Streaming timed out after 25s without transcript; resetting server connection\"\n"
                  "                )\n"
                  "                self.is_streaming = False\n"
                  "                self._streaming_started = None\n"
                  "                writer = self._writer\n"
                  "                await self.clear_server()\n"
                  "                if writer is not None:\n"
                  "                    writer.close()\n"
                  "                return\n"
                  "            # Forward to server\n"
                  "            await self.event_to_server(event)\n"
                  "        elif not self._awaiting_response:\n"
                  "            # Forward to wake word service\n"
                  "            await self.event_to_wake(event)\n",
              ),
              (
                  "        if self.is_streaming or (self.server_id is None):\n"
                  "            # Not detecting or no server connected\n"
                  "            return\n",
                  "        if self.is_streaming or self._awaiting_response or (self.server_id is None):\n"
                  "            # Not detecting or no server connected\n"
                  "            return\n",
              ),
              (
                  "            self.is_streaming = True\n"
                  "            _LOGGER.debug(\"Streaming audio\")\n",
                  "            self.is_streaming = True\n"
                  "            self._streaming_started = time.monotonic()\n"
                  "            _LOGGER.debug(\"Streaming audio\")\n",
              ),
          ]

          for old_text, new_text in replacements:
              assert old_text in src, f"Patch anchor not found: {old_text[:80]!r}"
              src = src.replace(old_text, new_text, 1)

          path.write_text(src)
        '';
      in
      pkgs.wyoming-satellite.overridePythonAttrs (old: {
        postPatch = (old.postPatch or "") + ''
          python3 ${patchScript}
        '';
      });
    user = "pawel";
    group = "users";
    name = "Laptop";
    uri = "tcp://127.0.0.1:10700";
    vad.enable = false;
    microphone = {
      # The laptop's built-in DMIC is quiet from across the room; boost gain
      # and keep noise suppression gentle so far-field speech stays crisp.
      autoGain = 15;
      noiseSuppression = 1;
    };
    sounds =
      let
        # Synthesize gentle, warm marimba-like chimes (22050 Hz 16-bit mono PCM)
        # instead of wyoming-satellite's sharp default electronic beeps.
        gentleChimes = pkgs.runCommand "bob-gentle-chimes" {
          nativeBuildInputs = [ pkgs.python3 ];
        } ''
          mkdir -p $out
          python3 - "$out" << 'PY'
          import math, os, struct, sys, wave

          SR = 22050
          out_dir = sys.argv[1]

          def render_chime(path, duration, notes, peak):
              n = int(SR * duration)
              buf = [0.0] * n
              for start, freq, decay, gain in notes:
                  i0 = int(start * SR)
                  attack = 0.020
                  for i in range(i0, n):
                      t = (i - i0) / SR
                      env = math.exp(-t / decay)
                      if t < attack:
                          env *= 0.5 * (1.0 - math.cos(math.pi * t / attack))
                      # Warm fundamental + subtle fast-decaying overtones (soft bell/marimba)
                      sig = (
                          0.86 * math.sin(2.0 * math.pi * freq * t)
                          + 0.11 * math.exp(-t / (decay * 0.45)) * math.sin(2.0 * math.pi * (2.0 * freq) * t)
                          + 0.03 * math.exp(-t / (decay * 0.25)) * math.sin(2.0 * math.pi * (3.0 * freq) * t)
                      )
                      buf[i] += gain * env * sig
              # Smooth cosine fade-out on the last 30 ms to guarantee zero click
              fade = int(SR * 0.030)
              for k in range(fade):
                  buf[n - 1 - k] *= 0.5 * (1.0 - math.cos(math.pi * k / fade))
              m = max((abs(x) for x in buf), default=1.0) or 1.0
              scale = peak * 32767.0 / m
              with wave.open(path, "wb") as w:
                  w.setnchannels(1)
                  w.setsampwidth(2)
                  w.setframerate(SR)
                  w.writeframes(struct.pack("<" + "h" * n, *(int(max(-32767, min(32767, x * scale))) for x in buf)))

          # Awake: warm, gentle rising fifth (G4 -> D5), soft volume (-12 dBFS)
          render_chime(
              os.path.join(out_dir, "awake.wav"),
              duration=0.38,
              notes=[
                  (0.000, 392.00, 0.105, 0.78),
                  (0.085, 587.33, 0.125, 1.00),
              ],
              peak=0.24,
          )
          # Done: matching soft falling fifth (D5 -> G4), even gentler (-15 dBFS)
          render_chime(
              os.path.join(out_dir, "done.wav"),
              duration=0.30,
              notes=[
                  (0.000, 587.33, 0.085, 0.85),
                  (0.075, 392.00, 0.105, 0.75),
              ],
              peak=0.18,
          )
          PY
        '';
      in
      {
        awake = "${gentleChimes}/awake.wav";
        done = "${gentleChimes}/done.wav";
      };
    extraArgs = [
      "--mic-volume-multiplier"
      "3.0"
      "--wake-uri"
      "tcp://127.0.0.1:10400"
      "--wake-word-name"
      "hej_bob"
      "--mic-seconds-to-mute-after-awake-wav"
      "0.25"
      "--zeroconf-name"
      "laptop-voice"
      "--zeroconf-host"
      "127.0.0.1"
    ];
  };
  systemd.services.wyoming-satellite = {
    requires = [ "wyoming-bob-wake.service" ];
    wants = [ "user@1000.service" ];
    after = [
      "wyoming-bob-wake.service"
      "user@1000.service"
    ];
    serviceConfig.RestartSec = 5;
  };
  # If pawel's background systemd user manager started before pawel was in the
  # audio group (first deploy without a reboot) and nobody is logged into GNOME
  # on seat0, restart user@1000 so PipeWire picks up the audio group right away.
  systemd.services.pawel-audio-group-refresh = {
    description = "Refresh pawel's PipeWire session if it lacks the audio group";
    wantedBy = [ "multi-user.target" ];
    before = [ "wyoming-satellite.service" ];
    path = [
      config.systemd.package
      pkgs.gawk
      pkgs.gnugrep
    ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      audio_gid=$(awk -F: '$1 == "audio" { print $3 }' /etc/group)
      pid=$(systemctl show -p MainPID --value user@1000.service 2>/dev/null || true)
      if [ -n "$audio_gid" ] && [ -n "$pid" ] && [ "$pid" != "0" ] && [ -r "/proc/$pid/status" ] \
        && ! grep -qE "^Groups:(.*[[:space:]])?''${audio_gid}([[:space:]]|$)" "/proc/$pid/status" \
        && ! loginctl list-sessions --no-legend | grep -qE 'pawel.*seat0'; then
        systemctl restart user@1000.service
        systemctl --no-block try-restart wyoming-satellite.service
      fi
    '';
  };

  # The laptop's own certificate authority, for HTTPS on the home Wi-Fi.
  # Nibomo works only over HTTPS, and no public authority signs certificates
  # for .local names, so the laptop creates its own authority the first time
  # and signs nginx's certificate with it. It can sign only names under
  # laptop.local, so a device that trusts it trusts nothing else because of
  # it. Each device installs it once, from http://laptop.local/laptop-ca.crt
  # (see the README); its key stays in /var/lib/laptop-ca. Once a week it
  # checks nginx's certificate and signs a new one two months before it runs
  # out. Apple devices take one that lasts at most 825 days, so it lasts 800.
  systemd.services.laptop-ca = {
    description = "Sign the laptop's HTTPS certificate with its own authority";
    wantedBy = [ "multi-user.target" ];
    startAt = "weekly";
    path = [ pkgs.openssl ];
    serviceConfig = {
      Type = "oneshot";
      StateDirectory = "laptop-ca";
      StateDirectoryMode = "0755"; # nginx reads its certificate here
    };
    script = ''
      cd /var/lib/laptop-ca
      umask 077
      if [ ! -s ca.key ] || [ ! -s ca.crt ]; then
        openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
          -keyout ca.key -out ca.crt -days 3650 -subj "/CN=laptop.local certificate authority" \
          -addext "basicConstraints=critical,CA:TRUE,pathlen:0" \
          -addext "keyUsage=critical,keyCertSign,cRLSign" \
          -addext "nameConstraints=critical,permitted;DNS:laptop.local,excluded;IP:0.0.0.0/0.0.0.0,excluded;IP:::/::"
        chmod 644 ca.crt
      fi
      names=${lib.escapeShellArg (lib.concatMapStringsSep "," (name: "DNS:${name}") (nibomoHosts ++ [ nibomoMailHost ]))}
      if [ ! -s server.key ] || [ "$(cat server.names 2>/dev/null)" != "$names" ] ||
        ! openssl x509 -in server.crt -noout -checkend $((60 * 24 * 3600)) >/dev/null 2>&1; then
        openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
          -keyout server.key.new -out server.csr -subj "/CN=laptop.local"
        printf '%s\n' "subjectAltName=$names" "basicConstraints=critical,CA:FALSE" \
          "keyUsage=critical,digitalSignature" "extendedKeyUsage=serverAuth" > server.ext
        openssl x509 -req -in server.csr -CA ca.crt -CAkey ca.key -days 800 \
          -set_serial "0x$(openssl rand -hex 16)" -extfile server.ext -out server.crt.new
        chgrp ${config.services.nginx.group} server.key.new
        chmod 640 server.key.new
        chmod 644 server.crt.new
        mv server.key.new server.key
        mv server.crt.new server.crt
        echo "$names" > server.names
        rm server.csr server.ext
        systemctl --no-block try-reload-or-restart nginx.service
      fi
    '';
  };
  # nginx can't start without its certificate.
  systemd.services.nginx = {
    wants = [ "laptop-ca.service" ];
    after = [ "laptop-ca.service" ];
  };

  # Nibomo: flashcards that come back just before you'd forget them, at
  # https://app.nibomo.laptop.local. Each device needs the laptop's
  # certificate authority (above) installed first. You sign in with any
  # address ending in @laptop.local and a code that lands in the laptop's own
  # mailbox, https://mail.nibomo.laptop.local: no mail leaves the laptop, so
  # Nibomo needs no email account. The iPhone app syncs with it too, under
  # Settings → Server, https://nibomo.laptop.local.
  #
  # It runs Nibomo's own Docker Compose setup: PostgreSQL, a store for images
  # (RustFS), the sign-in service, the API and a gateway (Caddy) that serves
  # the web app and passes the rest on, plus Mailpit for the sign-in codes.
  # The laptop builds Nibomo's images from the release below the first time,
  # which takes several minutes. Besides the one line its web app's build
  # gets (below), the laptop's changes to the setup are in the second compose
  # file below, so the rest of Nibomo's files stay as they are and its docs
  # (docs/self-hosting in its repo) apply, with the project name
  # nibomo-selfhost. nginx reaches the gateway at 127.0.0.1:8443 and Mailpit
  # at 127.0.0.1:8025; nothing else of Nibomo answers outside Docker. Its
  # data is in Docker's volumes nibomo-selfhost_pgdata and
  # nibomo-selfhost_objectdata, its secrets in /var/lib/nibomo/secrets.
  # `journalctl -u nibomo` shows what it's doing.
  #
  # To update, read the newer release's docs/self-hosting first in case the
  # setup changed, then change the tag below and set its hash to "": the
  # failed build prints the right one.
  # https://github.com/kirill-markin/flashcards-open-source-app/releases
  systemd.services.nibomo =
    let
      # Nibomo's release with one change: its web app calls the API and the
      # sign-in service at its own address, https://app.nibomo.laptop.local,
      # instead of at api. and auth., and nginx (above) passes those calls
      # on. Safari counts each .local name as a separate site, so it refuses
      # calls from app. to api. as cross-site and blocks their cookies.
      src = pkgs.applyPatches {
        name = "nibomo-source";
        src = pkgs.fetchFromGitHub {
          owner = "kirill-markin";
          repo = "flashcards-open-source-app";
          tag = "v1.45.0";
          hash = "sha256-GVcHxPnSl41sdSADtZ2mLhF6BUchIw0hogRYVcXb+RA=";
        };
        postPatch = ''
          substituteInPlace infra/selfhost/Dockerfile.gateway --replace-fail \
            "RUN npm run build" \
            "RUN VITE_API_BASE_URL=https://app.${nibomoDomain}/v1 VITE_AUTH_BASE_URL=https://app.${nibomoDomain} npm run build"
        '';
      };
      # The secrets Nibomo's compose.yml reads from files, made the first
      # time as Nibomo's own setup.sh makes them.
      longSecrets = [
        "db_owner_password"
        "db_backend_password"
        "db_auth_password"
        "db_reporting_password"
        "session_encryption_key"
        "backend_csrf_secret"
        "chat_live_auth_secret"
        "objectstore_root_secret_key"
        "objectstore_app_secret_key"
      ];
      shortSecrets = [
        "objectstore_root_access_key"
        "objectstore_app_access_key"
      ];
      signingKeys = [
        "oidc_signing_key"
        "local_auth_signing_key"
      ];
      secrets = longSecrets ++ shortSecrets ++ signingKeys ++ [ "local_auth_public_key" ];
      # The laptop's changes to Nibomo's compose.yml: the gateway answers
      # only nginx, Mailpit catches the sign-in codes (it keeps the last 100
      # messages, until it restarts), the network that reaches the internet
      # gets a fixed name for the firewall rules at the top, and the secrets
      # live in /var/lib/nibomo.
      laptopCompose = pkgs.writeText "nibomo-laptop.yml" (
        ''
          services:
            gateway:
              ports: !override ["127.0.0.1:8443:443"]
            mailpit:
              image: axllent/mailpit:v1.34.1
              restart: unless-stopped
              environment:
                MP_MAX_MESSAGES: 100
                MP_DISABLE_VERSION_CHECK: "true"
              ports: ["127.0.0.1:8025:8025"]
              networks: [edge]
          networks:
            edge:
              driver_opts:
                com.docker.network.bridge.name: br-nibomo
          secrets:
        ''
        + lib.concatMapStrings (name: "  ${name}:\n    file: /var/lib/nibomo/secrets/${name}\n") secrets
      );
      # Sends the sign-in codes to Mailpit, which offers no TLS (the mail never
      # leaves Docker), and lets any address under laptop.local sign up.
      # /var/lib/nibomo/env comes after it, so a setting there wins.
      laptopEnv = pkgs.writeText "nibomo-laptop.env" ''
        SMTP_URL='smtp://mailpit:1025?requireTLS=false'
        SMTP_FROM=nibomo@${nibomoDomain}
        LOCAL_AUTH_ALLOWED_EMAIL_DOMAINS=laptop.local
      '';
    in
    {
      description = "Nibomo flashcards";
      wantedBy = [ "multi-user.target" ];
      requires = [ "docker.service" ];
      wants = [ "network-online.target" ];
      after = [
        "docker.service"
        "network-online.target"
      ];
      path = [
        config.virtualisation.docker.package
        pkgs.openssl
      ];
      environment.NIBOMO_BASE_DOMAIN = nibomoDomain;
      serviceConfig = {
        StateDirectory = "nibomo";
        StateDirectoryMode = "0700";
        Restart = "on-failure";
        RestartSec = 60;
        TimeoutStopSec = 180; # PostgreSQL gets up to a minute to stop
      };
      script = ''
        cd /var/lib/nibomo
        umask 077
        mkdir -p secrets
        secret() {
          if [ ! -s "secrets/$1" ]; then
            "''${@:2}" > "secrets/$1.new"
            mv "secrets/$1.new" "secrets/$1"
          fi
        }
        for name in ${toString longSecrets}; do secret "$name" openssl rand -hex 32; done
        for name in ${toString shortSecrets}; do secret "$name" openssl rand -hex 12; done
        for name in ${toString signingKeys}; do secret "$name" openssl genrsa 2048; done
        secret local_auth_public_key openssl pkey -in secrets/local_auth_signing_key -pubout

        # Your own settings. Written anew as long as it sets nothing, so the
        # first version of it (all blanks, waiting for Gmail) gets replaced.
        grep -qE '^[A-Z_]+=.' env 2>/dev/null || cat > env <<'EOF'
        # Nibomo's settings. Edit them with `sudoedit /var/lib/nibomo/env`, then
        # run `sudo systemctl restart nibomo`. Put a value in single quotes if it
        # has a $ in it.
        #
        # Sign-in codes go to the laptop's own mailbox,
        # https://${nibomoMailHost}, and any address ending in
        # @laptop.local can sign up. To email them to real addresses instead,
        # set SMTP_URL, SMTP_FROM and LOCAL_AUTH_ALLOWED_EMAILS here, as
        # docs/self-hosting/sign-in.md in Nibomo's repo describes.

        # Optional: an OpenAI API key turns on Nibomo's AI chat for every account.
        OPENAI_API_KEY=
        EOF

        # Stays running and shows Nibomo's logs here; stopping this service
        # stops Nibomo.
        exec docker compose --project-name nibomo-selfhost \
          --env-file ${src}/infra/selfhost/env.example --env-file ${laptopEnv} \
          --env-file /var/lib/nibomo/env \
          -f ${src}/infra/selfhost/compose.yml -f ${laptopCompose} \
          up --build --remove-orphans
      '';
    };

  programs.firefox.enable = true;
  environment.systemPackages = with pkgs; [
    config.services.coder.package # the `coder` command, for you and your agents
    curl
    gh
    git
    rmapi # reMarkable cloud from the terminal
    rmapiFakecloud # the same for rmfakecloud
    vim
  ];

  # The NixOS release this laptop was first installed with. Leave it as is,
  # even after moving nixpkgs to a newer release.
  system.stateVersion = "26.05";
}
