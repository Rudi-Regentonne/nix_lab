{
  config,
  pkgs,
  lib,
  ...
}:
let
  network = import ../common/network.nix;
in
{
  imports = [
    ../disko.nix
    ../common
    ../modules/security/sops-compute.nix
    ../modules/services/databases/postgres.nix
    ../modules/services/databases/valkey.nix
    ../modules/services/network/traefik.nix
    ../modules/services/containers/authentik.nix
    ../modules/services/containers/altero.nix
    ../modules/services/containers/rustdesk-server.nix
    ../modules/services/backup/zotero-backup.nix
    ../modules/services/storage/nas.nix
    ../modules/services/containers/immich.nix
    ../modules/services/containers/homeassistant.nix
    ../modules/services/containers/mealie.nix
    ../modules/services/containers/crustypump.nix
    ../modules/services/containers/turmlauf.nix
  ];

  networking = {
    hostName = network.hosts.compute.hostName;
    useDHCP = false;

    interfaces.${network.hosts.compute.lanInterface}.ipv4.addresses = [
      {
        address = network.hosts.compute.ip;
        prefixLength = 24;
      }
    ];

    defaultGateway = {
      address = network.gateway;
      interface = network.hosts.compute.lanInterface;
    };

    nameservers = [ network.gateway ];

    firewall = {
      enable = true;
      interfaces.${network.ingressWireguard.interface} = {
        allowedTCPPorts = [ 8080 ] ++ network.rustdesk.tcpPorts;
        allowedUDPPorts = network.rustdesk.udpPorts;
      };
      # Immich is reachable only through the LAN Traefik entrypoint.
      interfaces.${network.hosts.compute.lanInterface} = {
        allowedTCPPorts = [
          80 # Traefik LAN HTTP (Immich, Hass, Mealie)
          1400 # Sonos HTTP control
        ];
        allowedUDPPorts = [
          1900 # SSDP / UPnP discovery (Sonos)
          5353 # mDNS discovery (ESPHome, HomeKit, Sonos)
        ];
        # SSDP M-SEARCH multicast queries receive unicast replies on ephemeral
        # UDP ports, which conntrack does not associate with the multicast send.
        allowedUDPPortRanges = [
          {
            from = 32768;
            to = 60999;
          }
        ];
      };
      checkReversePath = "loose";

      extraCommands = ''
        # Clamp MSS to PMTU over wg-ingress to eliminate packet fragmentation delays
        iptables -t mangle -A POSTROUTING -p tcp --tcp-flags SYN,RST SYN -o ${network.ingressWireguard.interface} -j TCPMSS --clamp-mss-to-pmtu
      '';
    };

    wireguard.interfaces.${network.ingressWireguard.interface} = {
      ips = [ "${network.ingressWireguard.compute.address}/24" ];
      privateKeyFile = config.sops.secrets."wireguard-ingress-private".path;
      mtu = 1420;
      peers = [
        {
          name = "shrek-ingress";
          publicKey = network.ingressWireguard.shrek.publicKey;
          allowedIPs = [ "${network.ingressWireguard.shrek.address}/32" ];
          persistentKeepalive = 25;
        }
      ];
      postSetup = ''
        ENDPOINT=$(cat ${config.sops.secrets."shrek-public-ip".path})
        ${pkgs.wireguard-tools}/bin/wg set ${network.ingressWireguard.interface} \
          peer ${network.ingressWireguard.shrek.publicKey} \
          endpoint "$ENDPOINT:${toString network.ingressWireguard.port}" \
          persistent-keepalive 25
      '';
    };
  };

  disko.devices.disk.main.device = "/dev/sda";

  # NAS and ZFS storage management
  lab.nas = {
    enable = true;
    hostId = "50faf9e4";
    poolName = "Paul";
    arcMaxGiB = 16;
    autoImport = true;
  };

  # Immich photo and video management
  lab.immich = {
    enable = true;
    autoStart = true;
    acceleration = "nvidia";
    # The 2GB Turing T400 produced invalid null embeddings with the v3.4.1
    # CUDA/TensorRT stack. Keep it available for NVENC, but run ML on CPU.
    nvidiaMachineLearning = false;
  };

  # Home Assistant smart home automation
  lab.homeassistant = {
    enable = true;
    autoStart = true;
  };

  # Mealie recipe management
  lab.mealie = {
    enable = true;
    autoStart = true;
  };

  # CrustyPump heatpump logger and dashboard
  lab.crustypump.enable = true;

  # Ulmer Münsterturmlauf registration watcher
  lab.turmlauf.enable = true;

  # Container Runtime: Podman with Docker CLI compatibility (like Dominik)
  virtualisation = {
    podman = {
      enable = true;
      dockerCompat = true;
      defaultNetwork.settings.dns_enabled = true;
    };
    oci-containers.backend = "podman";
  };

  # Unprivileged ports starting at 80 for rootless containers
  boot.kernel.sysctl = {
    "net.ipv4.ip_unprivileged_port_start" = 80;
  };

  # Automatic daily upgrade from GitHub (04:00 local, 05:00 remote push to shrek)
  lab.autoUpgrade = {
    enable = true;
    remoteTargets.shrek = {
      targetHost = "root@${network.hosts.shrek.ip}";
      dates = "05:00";
    };
  };

  # Monitoring hub + SMART disk monitoring
  lab.beszel = {
    hub.enable = true;
    agent.smartmon = true;
  };

  environment.systemPackages = with pkgs; [
    podman-compose
    pciutils
    usbutils
    htop
  ];
}
