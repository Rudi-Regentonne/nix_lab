{
  config,
  lib,
  pkgs,
  ...
}:

with lib;

let
  cfg = config.lab.autoUpgrade;
in
{
  options.lab.autoUpgrade = {
    enable = mkEnableOption "Automatic daily NixOS system upgrade from GitHub";
    repo = mkOption {
      type = types.str;
      default = "github:Rudi-Regentonne/nix_lab";
      description = "GitHub repository flake URI";
    };
    remoteTargets = mkOption {
      type = types.attrsOf (
        types.submodule {
          options = {
            targetHost = mkOption {
              type = types.str;
              description = "SSH target (e.g. root@10.10.10.1) for nixos-rebuild.";
            };
            dates = mkOption {
              type = types.str;
              default = "05:00";
              description = "Systemd OnCalendar schedule for remote upgrade.";
            };
            sshKeyFile = mkOption {
              type = types.str;
              default = "/root/.ssh/id_ed25519";
              description = "Path to SSH private key used to push closures to the target.";
            };
          };
        }
      );
      default = { };
      description = "Remote NixOS hosts built locally and pushed via nixos-rebuild.";
    };
  };

  config = mkMerge [
    (mkIf cfg.enable {
      system.autoUpgrade = {
        enable = true;
        flake = "${cfg.repo}#${config.networking.hostName}";
        dates = "04:00";
        flags = [ "-L" ];
        allowReboot = false;
      };

      system.activationScripts.logSystemDiff = {
        supportsDryActivation = true;
        text = ''
          if [ -e /run/current-system ] && [ -e "$systemConfig" ]; then
            echo "=== NixOS System Upgrade Diff ==="
            PATH="${pkgs.nix}/bin:$PATH" ${pkgs.nvd}/bin/nvd diff /run/current-system "$systemConfig" || true
          fi
        '';
      };
    })

    (mkIf (cfg.remoteTargets != { }) {
      systemd.services = mapAttrs' (
        name: target:
        nameValuePair "nixos-upgrade-${name}" {
          description = "Build and push NixOS upgrade for ${name}";
          after = [ "network-online.target" ];
          wants = [ "network-online.target" ];
          path = [
            pkgs.nixos-rebuild
            pkgs.nix
            pkgs.git
            pkgs.openssh
          ];
          serviceConfig = {
            Type = "oneshot";
          };
          script = ''
            set -euo pipefail
            key_dir="$(dirname "${target.sshKeyFile}")"
            mkdir -p "$key_dir"
            chmod 0700 "$key_dir"
            if [ ! -f "${target.sshKeyFile}" ]; then
              ssh-keygen -t ed25519 -N "" -C "autoUpgrade@${config.networking.hostName}" -f "${target.sshKeyFile}"
              echo "Generated deploy key; add ${target.sshKeyFile}.pub to ${name}'s authorizedKeys." >&2
            fi
            export NIX_SSHOPTS="-i ${target.sshKeyFile} -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new"
            nixos-rebuild switch --flake "${cfg.repo}#${name}" --target-host "${target.targetHost}" --refresh -L
          '';
        }
      ) cfg.remoteTargets;

      systemd.timers = mapAttrs' (
        name: target:
        nameValuePair "nixos-upgrade-${name}" {
          description = "Daily remote NixOS upgrade timer for ${name}";
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnCalendar = target.dates;
            Persistent = true;
          };
        }
      ) cfg.remoteTargets;
    })
  ];
}
