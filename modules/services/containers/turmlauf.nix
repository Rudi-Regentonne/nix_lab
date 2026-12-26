{
  config,
  lib,
  pkgs,
  ...
}:

with lib;

let
  cfg = config.lab.turmlauf;
in
{
  options.lab.turmlauf = {
    enable = mkEnableOption "Ulmer Münsterturmlauf registration watcher";

    image = mkOption {
      type = types.str;
      default = "ghcr.io/rudi-regentonne/turm-lauf:latest";
      description = "OCI image for the turmlauf watcher";
    };

    schedule = mkOption {
      type = types.str;
      default = "*-*-* 00,12:05:00";
      description = "systemd OnCalendar schedule for running the check";
    };

    dataLocation = mkOption {
      type = types.str;
      default = "/Paul/services/turmlauf";
      description = "Host path (ZFS dataset) for persistent turmlauf_state.json";
    };

    ghcrUser = mkOption {
      type = types.str;
      default = "Rudi-Regentonne";
      description = "GitHub username used to authenticate to private GHCR";
    };
  };

  config = mkIf cfg.enable {
    systemd.tmpfiles.rules = [
      "d ${cfg.dataLocation} 0755 root root - -"
    ];

    systemd.services.turmlauf = {
      description = "Ulmer Münsterturmlauf registration watcher";
      after = [
        "network-online.target"
        "sops-nix.service"
        "zfs-mount.service"
      ];
      wants = [ "network-online.target" ];
      unitConfig.RequiresMountsFor = cfg.dataLocation;
      serviceConfig = {
        Type = "oneshot";
        ExecStart = pkgs.writeShellScript "turmlauf-run" ''
          set -euo pipefail
          AUTHDIR="$(${pkgs.coreutils}/bin/mktemp -d)"
          AUTHFILE="$AUTHDIR/auth.json"
          trap '${pkgs.coreutils}/bin/rm -rf "$AUTHDIR"' EXIT

          ${pkgs.podman}/bin/podman login ghcr.io \
            -u ${escapeShellArg cfg.ghcrUser} \
            --password-stdin \
            --authfile "$AUTHFILE" \
            < ${escapeShellArg config.sops.secrets."ghcr-read-packages-token".path}

          ${pkgs.podman}/bin/podman run --rm \
            --pull=always \
            --authfile "$AUTHFILE" \
            --env-file ${escapeShellArg config.sops.templates."turmlauf.env".path} \
            -e TZ=${escapeShellArg config.time.timeZone} \
            -v ${escapeShellArg "${cfg.dataLocation}:/data"} \
            ${escapeShellArg cfg.image}
        '';
      };
    };

    systemd.timers.turmlauf = {
      description = "Scheduled Ulmer Münsterturmlauf check";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = cfg.schedule;
        Persistent = true;
      };
    };
  };
}
