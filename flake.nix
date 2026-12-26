{
  description = "Homelab Infrastructure: ISO Build, Colmena Provisioning, and SOPS Secrets";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    colmena.url = "github:zhaofengli/colmena";
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    devenv = {
      url = "github:cachix/devenv";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    git-hooks = {
      url = "github:cachix/git-hooks.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      disko,
      colmena,
      sops-nix,
      devenv,
      git-hooks,
    }@inputs:
    let
      system = "x86_64-linux";
      pkgs = import nixpkgs {
        inherit system;
        overlays = [
          (final: prev: {
            colmena = inputs.colmena.packages.${system}.colmena;
          })
        ];
      };
      installerCommon =
        { pkgs, ... }:
        {
          services.openssh.enable = true;
          users.users.qajus = {
            isNormalUser = true;
            extraGroups = [ "wheel" ];
            openssh.authorizedKeys.keys = [
              "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIK9XpFuOrdxXr5X2xxLDfcrvw6dKPM1fdjfnpkxrP4iU qajus@Frank"
            ];
          };
          security.sudo.wheelNeedsPassword = false;
          services.getty.autologinUser = pkgs.lib.mkForce "qajus";
          nix.settings = {
            experimental-features = [
              "nix-command"
              "flakes"
            ];
            trusted-users = [
              "root"
              "qajus"
            ];
          };
        };
    in
    {
      devShells.${system}.default = devenv.lib.mkShell {
        inherit inputs pkgs;
        modules = [ ./devenv.nix ];
      };

      nixosConfigurations.headless-bootstick = nixpkgs.lib.nixosSystem {
        inherit system;
        modules = [
          "${nixpkgs}/nixos/modules/installer/cd-dvd/installation-cd-minimal.nix"
          installerCommon
        ];
      };

      nixosConfigurations.netboot = nixpkgs.lib.nixosSystem {
        inherit system;
        modules = [
          "${nixpkgs}/nixos/modules/installer/netboot/netboot-minimal.nix"
          installerCommon
          (
            {
              config,
              lib,
              pkgs,
              ...
            }:
            {
              # Avoid Intel GPU/C-state/TPM hangs during netboot install on 10th-gen mini PCs.
              boot.kernelParams = [
                "nomodeset"
                "modprobe.blacklist=i915,xe"
                "intel_idle.max_cstate=1"
                "processor.max_cstate=1"
                "tpm_tis.interrupts=0"
              ];

              # Workaround for nixpkgs callPackage injecting pkgs.symlinks into makeInitrdNG.
              system.build.netbootRamdisk = lib.mkForce (
                pkgs.makeInitrdNG {
                  inherit (config.boot.initrd) compressor compressorArgs;
                  prepend = [ "${config.system.build.initialRamdisk}/initrd" ];
                  contents = [
                    {
                      source = config.system.build.squashfsStore;
                      target = "/nix-store.squashfs";
                    }
                  ];
                  symlinks = { };
                }
              );
            }
          )
        ];
      };

      formatter.${system} = pkgs.nixfmt;

      nixosConfigurations.renate = nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = { inherit inputs; };
        modules = [
          sops-nix.nixosModules.sops
          ./hosts/router
        ];
      };

      nixosConfigurations.compute0 = nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = { inherit inputs; };
        modules = [
          disko.nixosModules.disko
          sops-nix.nixosModules.sops
          ./hosts/compute.nix
        ];
      };

      nixosConfigurations.shrek = nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = { inherit inputs; };
        modules = [
          disko.nixosModules.disko
          sops-nix.nixosModules.sops
          ./hosts/shrek.nix
        ];
      };

      colmenaHive = colmena.lib.makeHive (import ./deployment/deployment.nix { inherit inputs; });
    };
}
