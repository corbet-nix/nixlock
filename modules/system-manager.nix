# SPDX-License-Identifier: MIT OR Apache-2.0
# The system plane for a non-NixOS Arch/CachyOS host managed by system-manager.
#
# This module declares PACKAGE INTENT only: the read-only lists
# `nixlock.archPackages` and `nixlock.aurPackages` are published for the
# consuming host to wire into its own Arch package plane
# (`nixarch.packages.pacman` / `nixarch.packages.aur`). There is deliberately
# no flake input edge to any Arch package repository here -- the lists are
# plain values the host connects, the same way sibling `nix*` deployers
# publish theirs.
#
# Why intent at all: on a non-NixOS Arch host the locker must run as the
# system binary (`/usr/bin/clck`) linked against the host's
# `/usr/lib/libpam.so.0`, not against a nix-store libpam. Declaring the AUR
# `clck` package here is what puts that binary on the host; the home-manager
# module then wraps it (see `lib.mkSystemWrapper`).
#
# The fingerprint half mirrors the NixOS plane (`modules/pam.nix`): when
# enabled it declares the dedicated PAM service file under
# `environment.etc."pam.d/<service>"` (root-owned, mode 0644, readable by the
# unprivileged locker) and the `fprintd` package intent. The service is
# dedicated to clck alone (SESSION-2) and must never be included elsewhere.
{ lib, config, ... }:
let
  cfg = config.nixlock;
  fp = cfg.fingerprint;
in
{
  options.nixlock = {
    install.enable = lib.mkEnableOption "declare the clck AUR package for a non-NixOS Arch host (links system libpam)";

    fingerprint = {
      enable = lib.mkEnableOption "the dedicated clck fingerprint PAM service and fprintd package intent on a non-NixOS host";

      service = lib.mkOption {
        type = lib.types.str;
        default = "clck-fingerprint";
        description = ''
          The dedicated fingerprint PAM service name (SESSION-2 contract:
          it must match `clck-[a-z0-9._-]+`, lowercase). The file is
          declared under `environment.etc."pam.d/<service>"` and is
          dedicated to clck alone.
        '';
      };

      maxTries = lib.mkOption {
        type = lib.types.ints.positive;
        default = 1;
        description = ''
          Finger attempts allowed per unlock try (`max-tries=`). One
          rejected finger equals one attempt in clck, so the default is 1.
        '';
      };

      timeout = lib.mkOption {
        type = lib.types.ints.between 1 39;
        default = 30;
        description = ''
          Seconds to wait for a finger (`timeout=`). Must stay strictly
          under clck's 40 s child deadline (SESSION-2).
        '';
      };

      installFprintd = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Declare the `fprintd` package in `nixlock.archPackages`. Set to
          false when fprintd is provided by another plane.
        '';
      };
    };

    archPackages = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      readOnly = true;
      description = ''
        Read-only Arch package intent to wire into the host's Arch package
        plane (for example `nixarch.packages.pacman`). Set only by this
        module; consumers must not override it.
      '';
    };

    aurPackages = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      readOnly = true;
      description = ''
        Read-only AUR package intent to wire into the host's AUR package
        plane (for example `nixarch.packages.aur`). Set only by this
        module; consumers must not override it.
      '';
    };
  };

  config = lib.mkMerge [
    {
      nixlock.archPackages = lib.optionals (fp.enable && fp.installFprintd) [ "fprintd" ];
      nixlock.aurPackages = lib.optionals cfg.install.enable [ "clck" ];
    }
    (lib.mkIf fp.enable {
      assertions = [
        {
          assertion = builtins.match "clck-[a-z0-9._-]+" fp.service != null;
          message = ''
            nixlock.fingerprint.service must match clck-[a-z0-9._-]+
            (SESSION-2 dedicated clck- lowercase naming), got "${fp.service}".
          '';
        }
      ];

      environment.etc."pam.d/${fp.service}" = {
        mode = "0644";
        text = ''
          # clck's dedicated fingerprint unlock, tried in parallel with the password service.
          # Used by clck only; include nowhere else.
          auth required pam_fprintd.so max-tries=${toString fp.maxTries} timeout=${toString fp.timeout}
        '';
      };
    })
  ];
}
