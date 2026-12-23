# NixOS system configuration shared by every host (KDE Plasma 6 on Wayland).
# What differs between machines comes from hosts/<name>/host.nix (`host`
# below); hardware.nix turns those values into driver and power settings.
#
# Rebuild:   sudo bash scripts/apply.sh          (or nixos-rebuild switch --flake /etc/nixos#<host>)
# Rollback:  sudo nixos-rebuild switch --rollback   (or pick an older generation at boot)

{
  config,
  pkgs,
  lib,
  host,
  ...
}:
let
  # Breeze SDDM login theme with our wallpaper as the background.
  sddmTheme = pkgs.runCommandLocal "sddm-breeze-nixos" { } ''
    theme="$out/share/sddm/themes/breeze-nixos"
    mkdir -p "$theme"
    cp -r ${pkgs.kdePackages.plasma-desktop}/share/sddm/themes/breeze/. "$theme"/
    chmod -R u+w "$theme"
    sed -i "s#^background=.*#background=${./wallpaper/nixos.png}#" "$theme/theme.conf"
  '';
in
{
  imports = [
    ./hardware.nix
    ./hardening.nix
  ]
  # Secure Boot (lanzaboote); on by default, opt out per host with
  # `secureBoot = false`. Runbook in the README.
  ++ lib.optional host.secureBoot ./secureboot.nix;

  # Invariants that must survive every later edit. Assertions see the merged,
  # post-mkForce value, so they also catch a module quietly overriding a setting.
  assertions = [
    {
      assertion = config.boot.lanzaboote.enable == host.secureBoot;
      message = ''
        Secure Boot (lanzaboote) must match host.secureBoot: on when it is true,
        off when it is false. configuration.nix imports secureboot.nix through
        lib.optional host.secureBoot, so flipping host.secureBoot flips both.
      '';
    }
    {
      assertion = !host.secureBoot || !config.boot.loader.systemd-boot.enable;
      message = ''
        With Secure Boot on, lanzaboote owns the ESP while the stock systemd-boot
        module stays forced off. With the plain loader installed alongside it,
        an unsigned entry is bootable and verification is decorative.
      '';
    }
    {
      assertion = config.networking.firewall.enable;
      message = "The host firewall must stay on; these machines join untrusted networks.";
    }
    {
      assertion = config.security.sudo.wheelNeedsPassword;
      message = "sudo must keep prompting for a password; passwordless wheel erases the login boundary.";
    }
  ];

  # Nix
  nix.settings = {
    experimental-features = [
      "nix-command"
      "flakes"
    ];
    auto-optimise-store = true;
    # Only root is trusted: a trusted user can set substituters and sign-off
    # settings that amount to passwordless root, which would contradict the
    # sudo-password assertion above.
    trusted-users = [ "root" ];
    # Keep dev-shell dependencies alive across garbage collection (nix-direnv).
    keep-outputs = true;
    keep-derivations = true;
    extra-substituters = [ "https://nix-community.cachix.org" ];
    extra-trusted-public-keys = [
      "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
    ];
  };
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 30d";
  };

  # nh: nicer nixos-rebuild/home-manager with build tree + generation diffs (`nh os switch`).
  # Points at the /etc/nixos mirror that apply.sh writes (.git and the gitignored
  # secrets excluded, the host directory kept), not the raw clone: a path: flake of
  # the clone copies the whole worktree into the world-readable /nix/store. Run
  # scripts/apply.sh to refresh the mirror before `nh os switch`.
  programs.nh = {
    enable = true;
    flake = "path:/etc/nixos";
  };
  # comma: run any package once without installing it (`, <cmd>`), using a prebuilt index.
  programs.nix-index.enable = true;
  programs.nix-index-database.comma.enable = true;

  # Boot. systemd-boot auto-detects the Windows Boot Manager, so dual-boot needs
  # no extra configuration.
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.loader.systemd-boot.configurationLimit = 2; # minimal boot menu; keep 2 for rollback
  boot.loader.systemd-boot.editor = false; # block init=/bin/sh login bypass at the boot menu
  boot.loader.timeout = 5;
  boot.tmp.cleanOnBoot = true;

  # Networking (the hostname is the hosts/<name> directory, set in flake.nix)
  networking.networkmanager.enable = true;
  networking.firewall.enable = true;

  # Time & locale
  time.timeZone = host.timeZone;
  i18n.defaultLocale = host.locale;
  i18n.extraLocaleSettings =
    if host.regionalLocale == null then
      { }
    else
      {
        LC_ADDRESS = host.regionalLocale;
        LC_IDENTIFICATION = host.regionalLocale;
        LC_MEASUREMENT = host.regionalLocale;
        LC_MONETARY = host.regionalLocale;
        LC_NAME = host.regionalLocale;
        LC_NUMERIC = host.regionalLocale;
        LC_PAPER = host.regionalLocale;
        LC_TELEPHONE = host.regionalLocale;
        LC_TIME = host.regionalLocale;
      };

  # Desktop: KDE Plasma 6 on Wayland
  services.xserver.enable = true;
  services.displayManager.sddm.enable = true;
  services.displayManager.sddm.wayland.enable = true;
  services.displayManager.sddm.theme = "breeze-nixos"; # our wallpaper on the login screen
  services.desktopManager.plasma6.enable = true;
  services.xserver.xkb = {
    layout = host.keyboard;
    variant = "";
  };
  console.keyMap = host.keyboard;
  programs.dconf.enable = true;
  # Opens TCP/UDP 1714-1764 on all interfaces (the module has no per-interface
  # switch). Acceptable here: the firewall is otherwise default-deny and these
  # ports matter only on trusted LANs. Scope them per host with
  # networking.firewall.interfaces.<iface> if a machine joins hostile networks.
  programs.kdeconnect.enable = true;
  programs.fish.enable = true; # completions/vendor setup; used as kitty's shell, not login

  # Audio: PipeWire
  services.pulseaudio.enable = false;
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
  };

  # Hardware & maintenance (drivers, power and firmware updates live in hardware.nix)
  services.printing.enable = true;
  hardware.bluetooth.enable = true;
  hardware.bluetooth.powerOnBoot = true;
  zramSwap.enable = true;
  services.earlyoom.enable = true; # kill runaway processes before the system freezes

  boot.kernel.sysctl = {
    # zram is RAM-fast, not rotational: read one page at a time, no readahead.
    "vm.page-cluster" = 0;
    # 128 instances is low once editors, watchers and direnv are all running.
    "fs.inotify.max_user_instances" = 512;
  };

  # Keep the journal persistent (it is the record when debugging boots) but
  # bounded — the default ceiling is min(10% of the filesystem, 4G).
  services.journald.settings.Journal = {
    SystemMaxUse = "1G";
    SystemMaxFileSize = "128M";
  };

  # Containers & VMs
  virtualisation.docker = {
    enable = true;
    # Rootless so the user drives Docker without the root-equivalent docker group.
    rootless = {
      enable = true;
      setSocketVariable = true;
      # The rootless daemon reads its own settings, not daemon.settings below.
      daemon.settings.ip = "127.0.0.1";
    };
    # Published ports bind to loopback unless a container names an address, so
    # `-p 8080:80` does not expose the container past the firewall on every interface.
    daemon.settings.ip = "127.0.0.1";
  };
  virtualisation.podman = {
    enable = true;
    dockerCompat = false; # docker itself provides the `docker` command
  };
  virtualisation.libvirtd.enable = true;
  programs.virt-manager.enable = true;

  # Security
  security.sudo.execWheelOnly = true;
  # AppArmor's LSM is active so that packages shipping their own profile are
  # confined; NixOS loads no profile set of its own, because the stock upstream
  # profiles match Debian-style paths rather than /nix/store.
  security.apparmor.enable = true;
  # auditd stays off: with no rule set it records nothing actionable while running
  # a privileged daemon. Enable it together with security.audit.rules if a trail is needed.
  security.auditd.enable = false;
  services.clamav.updater.enable = true; # keep on-demand clamscan definitions current

  # Mesh + on-demand VPN alongside Mullvad.
  services.tailscale.enable = true;

  # Local LLM runtime (CPU) serving on localhost:11434; pull models with `ollama run`.
  services.ollama.enable = true;

  # Firefox with telemetry and sponsored content disabled.
  programs.firefox = {
    enable = true;
    policies = {
      DisableTelemetry = true;
      DisableFirefoxStudies = true;
      DisablePocket = true;
      EnableTrackingProtection = {
        Value = true;
        Cryptomining = true;
        Fingerprinting = true;
      };
      FirefoxHome = {
        Pocket = false;
        SponsoredPocket = false;
        SponsoredTopSites = false;
      };
      UserMessaging = {
        ExtensionRecommendations = false;
        SkipOnboarding = true;
      };
    };
  };

  # Plasma browser integration for Chrome: native-messaging manifest plus a managed
  # policy that auto-installs the extension (hence "Managed by your organization").
  environment.etc."opt/chrome/native-messaging-hosts/org.kde.plasma.browser_integration.json".source =
    "${pkgs.kdePackages.plasma-browser-integration}/etc/opt/chrome/native-messaging-hosts/org.kde.plasma.browser_integration.json";
  environment.etc."opt/chrome/policies/managed/plasma-browser-integration.json".text =
    builtins.toJSON
      {
        ExtensionSettings."cimiefiiaegbelhefglklhhakcgmhkai" = {
          installation_mode = "normal_installed";
          update_url = "https://clients2.google.com/service/update2/crx";
        };
      };
  programs.firefox.nativeMessagingHosts.packages = [ pkgs.kdePackages.plasma-browser-integration ];

  # Encrypted DNS (opportunistic DoT). No global DNS= override — a forced resolver
  # would leak around the VPN; Quad9 applies only when a link provides no DNS.
  services.resolved = {
    enable = true;
    settings.Resolve = {
      DNSOverTLS = "opportunistic";
      DNSSEC = "allow-downgrade";
      FallbackDNS = "9.9.9.9#dns.quad9.net 149.112.112.112#dns.quad9.net";
    };
  };

  # Run foreign dynamically linked binaries: VS Code extensions, language servers,
  # and the self-updating Claude Code in ~/.local/bin (kept out of nixpkgs on
  # purpose so its own updater manages it).
  programs.nix-ld.enable = true;

  programs.wireshark.enable = true; # capture permissions via the wireshark group
  programs.appimage = {
    enable = true;
    binfmt = true;
  };
  # Flatpak; add Flathub once:
  #   flatpak remote-add --if-not-exists flathub https://flathub.org/repo/flathub.flatpakrepo
  services.flatpak.enable = true;

  nixpkgs.config.allowUnfree = true;

  # Fonts
  fonts.packages = with pkgs; [
    noto-fonts
    noto-fonts-color-emoji
    noto-fonts-cjk-sans
    liberation_ttf
    jetbrains-mono
    fira-code
    nerd-fonts.jetbrains-mono
    nerd-fonts.fira-code
  ];

  # Users
  users.users.${host.user} = {
    isNormalUser = true;
    description = host.userDescription;
    extraGroups = [
      "networkmanager"
      "wheel"
      "libvirtd"
      "wireshark"
    ];
    packages = with pkgs; [ kdePackages.kate ];
  };

  # System packages
  environment.systemPackages = with pkgs; [
    sddmTheme # custom SDDM login theme (Breeze + our wallpaper)

    # Core CLI
    git
    curl
    wget
    file
    tree
    unzip
    zip
    p7zip

    # Editors
    neovim # the user config is not managed here
    vscode-fhs # FHS build so extensions that ship binaries work

    # Everyday apps
    google-chrome
    discord
    vlc
    mpv
    libreoffice-qt
    thunderbird
    keepassxc
    easyeffects # per-app audio EQ/effects
    kdePackages.okular
    kdePackages.gwenview
    kdePackages.ark
    kdePackages.filelight
    kdePackages.kcalc
    kdePackages.isoimagewriter # write ISOs to USB (Rufus/Etcher analog)

    # Terminal (kitty runs fish; both configured in dotfiles/)
    kitty
    fastfetch # themed system info (run `fastfetch`)

    # Theming — Nord (arctic blue-grey); select in System Settings > Appearance
    nordic # Plasma + Kvantum + GTK Nord theme
    nordzy-icon-theme
    papirus-icon-theme # complete coverage — fixes the missing "?" tray icons
    nordzy-cursor-theme
    kdePackages.qtstyleplugin-kvantum # Kvantum style engine

    # Git tooling
    gh
    github-desktop
    lazygit
    git-lfs
    delta

    # Database / API / local-LLM dev clients
    dbeaver-bin
    bruno
    ollama
    android-tools # adb + fastboot

    # Shell & CLI quality of life
    direnv
    nix-direnv
    starship
    zoxide
    fzf
    yazi
    ripgrep
    fd
    bat
    eza
    jq
    yq
    just
    shellcheck
    shfmt
    httpie
    tmux
    htop
    btop
    wl-clipboard
    docker-compose

    # Nix tooling
    nil
    nixfmt
    statix
    deadnix

    # Languages & package managers (anything else: per-project via direnv)
    python3
    uv
    pipx
    ruff
    nodejs_22
    pnpm
    yarn
    bun
    rustc
    cargo
    rust-analyzer
    clippy
    rustfmt
    go
    gopls
    gotools
    jdk
    maven
    gradle
    gcc
    clang
    gnumake
    cmake
    pkg-config
    gdb
    pyright
    typescript-language-server
    lua-language-server
    bash-language-server
    yaml-language-server
    dockerfile-language-server
    ansible-language-server
    terraform-ls
    marksman
    stylua
    black
    isort
    prettierd

    # Sysadmin
    ncdu
    dust
    duf
    rsync
    rclone
    dnsutils
    whois
    traceroute
    mtr
    iperf3
    lsof
    strace
    lm_sensors
    pciutils
    usbutils
    lshw
    smartmontools
    ansible
    parted
    gptfdisk

    # Cloud / IaC / Kubernetes (system engineering)
    kubectl
    kubectx
    k9s
    kubernetes-helm
    opentofu
    lazydocker
    dive
    sops
    age

    # Network security (wireshark comes via programs.wireshark)
    nmap
    tcpdump
    socat
    netcat-gnu
    burpsuite # web pentesting proxy
    clamav # on-demand malware scanner
    wireguard-tools

    # Diagnostics
    libva-utils # vainfo: verify VAAPI
    vulkan-tools
  ];

  # Release compatibility marker, per host — never change after install.
  system.stateVersion = host.stateVersion;
}
