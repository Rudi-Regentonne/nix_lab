{ pkgs, ... }:

{
  devenv.root =
    let
      root = builtins.getEnv "PWD";
    in
    if root != "" then root else "/tmp";

  packages = with pkgs; [
    colmena
    sops
    age
    ssh-to-age
    nixos-anywhere
    mkpasswd
    git
    jq
    wireguard-tools
    qrencode
    pixiecore
    dnsmasq
  ];

  git-hooks.hooks.nixfmt-check = {
    enable = true;
    name = "Check Nix formatting";
    entry = "${pkgs.nix}/bin/nix fmt -- --check";
    files = "\\.nix$";
  };

  scripts.bootstrap-node.exec = ''
    REPO_DIR="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
    exec "$REPO_DIR/scripts/bootstrap-node.sh" "$@"
  '';

  scripts.edit-secrets.exec = ''
    REPO_DIR="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
    export SOPS_AGE_KEY_FILE="''${SOPS_AGE_KEY_FILE:-$HOME/.config/sops/age/keys.txt}"
    TARGET="''${1:-common}"
    TARGET="''${TARGET%.yaml}"
    FILE="$REPO_DIR/secrets/$TARGET.yaml"
    if [ ! -f "$FILE" ]; then
      echo "Unknown secrets file: $FILE"
      echo "Available: $(ls -1 "$REPO_DIR/secrets"/*.yaml | xargs -n1 basename | sed 's/\.yaml$//' | tr '\n' ' ')"
      exit 1
    fi
    sops "$FILE"
  '';

  scripts.set-password.exec = ''
    REPO_DIR="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
    exec "$REPO_DIR/scripts/set-password.sh" "$@"
  '';

  scripts.deploy.exec = ''
    REPO_DIR="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
    exec "$REPO_DIR/scripts/deploy.sh" "$@"
  '';

  scripts.flash-bootstick.exec = ''
    REPO_DIR="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
    exec "$REPO_DIR/scripts/flash-bootstick.sh" "$@"
  '';

  scripts.pxe-boot.exec = ''
    REPO_DIR="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
    exec "$REPO_DIR/scripts/pxe-boot.sh" "$@"
  '';

  scripts.wg-client.exec = ''
    REPO_DIR="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
    exec "$REPO_DIR/scripts/wg-client.sh" "$@"
  '';

  scripts.add-wg-client.exec = ''
    REPO_DIR="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
    exec "$REPO_DIR/scripts/wg-client.sh" add "$@"
  '';

  scripts.fmt.exec = ''
    ${pkgs.nixfmt-tree}/bin/treefmt .
  '';
  enterShell = ''
    export SOPS_AGE_KEY_FILE="''${SOPS_AGE_KEY_FILE:-$HOME/.config/sops/age/keys.txt}"
    export EDITOR="''${EDITOR:-nvim}"

    echo "❄️ nix_lab devenv loaded."
    echo "Available helper commands:"
    echo "  set-password [key] [file]  - Interactively set & hash password (default: common.yaml)"
    echo "  edit-secrets [name]        - Edit secrets/<name>.yaml with $EDITOR (default: common)"
    echo "  bootstrap-node <host> <ip> - Provision a fresh node via nixos-anywhere"
    echo "  deploy [colmena args...]   - Run colmena apply"
    echo "  flash-bootstick [device]   - Build and write headless ISO (e.g. /dev/sda)"
    echo "  pxe-boot [--direct <if>]   - Start temporary PXE netboot server (pixiecore)"
    echo "  wg-client [client]         - Display WireGuard profile & QR code (or list all)"
    echo "  add-wg-client [name]       - Create & encrypt a new WireGuard client"
    echo "  fmt "
  '';
}
