{ config, ... }:

let
  network = import ../../common/network.nix;
  computeSecrets = ../../secrets/compute.yaml;
in
{
  sops = {
    secrets = {
      "authentik-secret-key".sopsFile = computeSecrets;
      "authentik-bootstrap-password".sopsFile = computeSecrets;
      "altero-oidc-client-secret".sopsFile = computeSecrets;
      "immich-oidc-client-secret".sopsFile = computeSecrets;
      "mealie-oidc-client-secret".sopsFile = computeSecrets;
      "webdav-host".sopsFile = computeSecrets;
      "webdav-user".sopsFile = computeSecrets;
      "webdav-password".sopsFile = computeSecrets;
      "restic-password".sopsFile = computeSecrets;
      "smtp-host".sopsFile = computeSecrets;
      "smtp-port".sopsFile = computeSecrets;
      "smtp-username".sopsFile = computeSecrets;
      "smtp-password".sopsFile = computeSecrets;
      "smtp-from".sopsFile = computeSecrets;
      "altero-smtp-url".sopsFile = computeSecrets;
      "shrek-public-ip".sopsFile = computeSecrets;
      "crustypump-pin".sopsFile = computeSecrets;
      "turmlauf-mail-to".sopsFile = computeSecrets;
      "ghcr-read-packages-token".sopsFile = computeSecrets;
      "wireguard-ingress-private" = {
        sopsFile = computeSecrets;
        mode = "0400";
      };
    };

    templates."authentik.env" = {
      content = ''
        AUTHENTIK_SECRET_KEY=${config.sops.placeholder."authentik-secret-key"}
        AUTHENTIK_BOOTSTRAP_PASSWORD=${config.sops.placeholder."authentik-bootstrap-password"}
        ALTERO_OIDC_CLIENT_SECRET=${config.sops.placeholder."altero-oidc-client-secret"}
        IMMICH_OIDC_CLIENT_SECRET=${config.sops.placeholder."immich-oidc-client-secret"}
        MEALIE_OIDC_CLIENT_SECRET=${config.sops.placeholder."mealie-oidc-client-secret"}
        AUTHENTIK_EMAIL__HOST=${config.sops.placeholder."smtp-host"}
        AUTHENTIK_EMAIL__PORT=${config.sops.placeholder."smtp-port"}
        AUTHENTIK_EMAIL__USERNAME=${config.sops.placeholder."smtp-username"}
        AUTHENTIK_EMAIL__PASSWORD=${config.sops.placeholder."smtp-password"}
        AUTHENTIK_EMAIL__FROM=${config.sops.placeholder."smtp-from"}
        AUTHENTIK_EMAIL__USE_TLS=false
        AUTHENTIK_EMAIL__USE_SSL=true
      '';
      owner = "root";
      group = "root";
      mode = "0400";
      restartUnits = [
        "podman-authentik-server.service"
        "podman-authentik-worker.service"
      ];
    };

    templates."altero.env" = {
      content = ''
        ALTERO_SMTP_URL=${config.sops.placeholder."altero-smtp-url"}
        ALTERO_MAIL_FROM=${config.sops.placeholder."smtp-from"}
      '';
      owner = "root";
      group = "root";
      mode = "0400";
      restartUnits = [ "podman-altero.service" ];
    };

    templates."immich-config.yaml" = {
      content = ''
        server:
          externalDomain: "https://immich.${network.publicDomain}"
        oauth:
          enabled: true
          issuerUrl: "https://auth.${network.publicDomain}/application/o/immich/"
          clientId: "immich"
          clientSecret: "${config.sops.placeholder."immich-oidc-client-secret"}"
          scope: "openid email profile"
          signingAlgorithm: "RS256"
          autoRegister: true
          autoLaunch: false
          buttonText: "Login with Authentik"
          mobileOverrideEnabled: true
          mobileRedirectUri: "app.immich:///oauth-callback"
        notifications:
          smtp:
            enabled: true
            from: "${config.sops.placeholder."smtp-from"}"
            transport:
              host: "${config.sops.placeholder."smtp-host"}"
              port: ${config.sops.placeholder."smtp-port"}
              secure: true
              username: "${config.sops.placeholder."smtp-username"}"
              password: "${config.sops.placeholder."smtp-password"}"
              ignoreCert: false
      '';
      owner = "qajus";
      group = "root";
      mode = "0400";
      restartUnits = [ "podman-immich-server.service" ];
    };

    templates."mealie.env" = {
      content = ''
        OIDC_AUTH_ENABLED=true
        OIDC_SIGNUP_ENABLED=true
        OIDC_CONFIGURATION_URL=https://auth.${network.publicDomain}/application/o/mealie/.well-known/openid-configuration
        OIDC_CLIENT_ID=mealie
        OIDC_CLIENT_SECRET=${config.sops.placeholder."mealie-oidc-client-secret"}
        OIDC_PROVIDER_NAME=Authentik
        OIDC_REMEMBER_ME=true
      '';
      owner = "root";
      group = "root";
      mode = "0400";
      restartUnits = [ "podman-mealie.service" ];
    };

    templates."crustypump.env" = {
      content = ''
        HEATPUMP_PIN=${config.sops.placeholder."crustypump-pin"}
      '';
      owner = "root";
      group = "root";
      mode = "0400";
      restartUnits = [ "podman-crustypump.service" ];
    };

    templates."turmlauf.env" = {
      content = ''
        SMTP_HOST=${config.sops.placeholder."smtp-host"}
        SMTP_PORT=${config.sops.placeholder."smtp-port"}
        SMTP_USER=${config.sops.placeholder."smtp-username"}
        SMTP_PASS=${config.sops.placeholder."smtp-password"}
        MAIL_FROM=${config.sops.placeholder."smtp-from"}
        MAIL_TO=${config.sops.placeholder."turmlauf-mail-to"}
      '';
      owner = "root";
      group = "root";
      mode = "0400";
    };
  };
}
