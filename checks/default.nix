# SPDX-License-Identifier: MIT OR Apache-2.0
# Eval-time checks on the locker's Nix modules -- the render-time assertions that
# `nix flake check` alone never makes (it confirms a `*Modules` entry IS a
# module, then never evaluates it). Both modules are evaluated with zero extra
# flake inputs:
#
#   - `eval-checks` evaluates `modules/pam.nix` through nixpkgs'
#     `nixos/lib/eval-config.nix`, verifying AUTH-3 fail-closed PAM service
#     registration, service attributes, custom names, and legacy alias wiring.
#   - `home-eval-checks` evaluates `home/lock.nix` through `lib.evalModules`
#     against minimal Home Manager and `nixdesktop` stubs, verifying rendered
#     `config.json`, optional socket keys, standalone evaluation without
#     `nixdesktop`, `SESSION-2` / `KIOSKD-4` assertions, and legacy alias wiring.
#
# (AUTH-3, SESSION-2, and KIOSKD-4 are specified in corbet-libre/clck
# BEHAVIORS.md, the single source for behavior.)
#
# The locker's own behaviour (unit tests, kiosk wire protocol, headless
# acceptance) lives in corbet-libre/clck and runs in cargo CI there.
{ pkgs, nixpkgs }:
let
  lib = pkgs.lib;
  system = pkgs.stdenv.hostPlatform.system;

  # eval-config.nix is nixpkgs' own supported entry point for evaluating a
  # NixOS configuration outside a full system build. We only ever read one
  # option off `config`, so nothing forces a bootloader or fileSystems.
  evalPam =
    extra:
    (import (nixpkgs + "/nixos/lib/eval-config.nix") {
      inherit system;
      modules = [
        ../modules/pam.nix
        extra
      ];
    }).config;

  enabled = evalPam { nixlock.pam.enable = true; };
  disabled = evalPam { };
  custom = evalPam {
    nixlock.pam = {
      enable = true;
      service = "custom-lock";
    };
  };
  legacyPam = evalPam { clck.pam.enable = true; };

  hasService = c: c.security.pam.services ? nixlock;

  pamAssertions = [
    {
      name = "pam-service-present-when-enabled";
      ok = hasService enabled;
    }
    {
      name = "pam-service-attributes-when-enabled";
      ok =
        enabled.security.pam.services.nixlock.unixAuth == true
        && enabled.security.pam.services.nixlock.startSession == false;
    }
    {
      name = "pam-service-absent-when-disabled";
      ok = !(hasService disabled);
    }
    {
      name = "pam-custom-service-name";
      ok = (custom.security.pam.services ? custom-lock) && !(hasService custom);
    }
    {
      name = "pam-legacy-clck-alias";
      ok = hasService legacyPam && legacyPam.warnings != [ ];
    }
  ];

  pamFailures = lib.filter (a: !a.ok) pamAssertions;

  homeStubBase = {
    options = {
      home.packages = lib.mkOption {
        type = lib.types.listOf lib.types.package;
        default = [ ];
      };
      xdg.configFile = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule {
            options.text = lib.mkOption {
              type = lib.types.str;
              default = "";
            };
          }
        );
        default = { };
      };
      assertions = lib.mkOption {
        type = lib.types.listOf lib.types.anything;
        default = [ ];
      };
      warnings = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
      };
    };
  };

  nixdesktopStub = {
    options.nixdesktop.session.idleAndLock = {
      lockCommand = lib.mkOption {
        type = lib.types.str;
        default = "swaylock";
      };
      lockAfterSeconds = lib.mkOption {
        type = lib.types.nullOr lib.types.ints.positive;
        default = null;
      };
      suspendAfterSeconds = lib.mkOption {
        type = lib.types.nullOr lib.types.ints.positive;
        default = null;
      };
    };
  };

  stubPkg = pkgs.emptyFile;

  evalHome =
    extra:
    (lib.evalModules {
      modules = [
        homeStubBase
        nixdesktopStub
        ../home/lock.nix
        extra
      ];
    }).config;

  evalHomeStandalone =
    extra:
    (lib.evalModules {
      modules = [
        homeStubBase
        ../home/lock.nix
        extra
      ];
    }).config;

  failedAssertions = c: lib.filter (a: !a.assertion) c.assertions;
  parsedConfig = c: builtins.fromJSON c.xdg.configFile."clck/config.json".text;

  homeDisabled = evalHome { nixlock.enable = false; };
  homeMinimal = evalHome {
    nixlock = {
      enable = true;
      package = stubPkg;
    };
  };
  homeFull = evalHome {
    nixlock = {
      enable = true;
      package = stubPkg;
      kioskOutputs = [ "DP-3" ];
      kioskCommand = [ "example-board" ];
      pamService = "swaylock";
      fingerprintPamService = "clck-fingerprint";
      debug = true;
      socketPath = "/run/user/1000/clck.sock";
      controlSocketPath = "/run/user/1000/clck-control.sock";
      liveSocketPath = "/run/user/1000/clck-live.sock";
      lockAfterSeconds = 300;
      suspendAfterSeconds = 600;
    };
  };
  homeOverridden = evalHome {
    nixdesktop.session.idleAndLock.lockCommand = "other-locker";
    nixlock = {
      enable = true;
      package = stubPkg;
    };
  };
  homeStandalone = evalHomeStandalone {
    nixlock = {
      enable = true;
      package = stubPkg;
      wireLockCommand = false;
    };
  };
  homeWireWithoutNixdesktop = evalHomeStandalone {
    nixlock = {
      enable = true;
      package = stubPkg;
      wireLockCommand = true;
    };
  };
  homeWireFalse = evalHome {
    nixlock = {
      enable = true;
      package = stubPkg;
      wireLockCommand = false;
      lockAfterSeconds = 300;
    };
  };
  homeFpBadPrefix = evalHome {
    nixlock = {
      enable = true;
      package = stubPkg;
      fingerprintPamService = "swaylock";
    };
  };
  homeFpUppercase = evalHome {
    nixlock = {
      enable = true;
      package = stubPkg;
      fingerprintPamService = "clck-FP";
    };
  };
  homeFpSameAsPam = evalHome {
    nixlock = {
      enable = true;
      package = stubPkg;
      pamService = "clck-lock";
      fingerprintPamService = "clck-lock";
    };
  };
  homeLiveSocketCollision = evalHome {
    nixlock = {
      enable = true;
      package = stubPkg;
      socketPath = "/run/user/1000/same.sock";
      liveSocketPath = "/run/user/1000/same.sock";
    };
  };
  homeLegacy = evalHomeStandalone {
    clck = {
      enable = true;
      package = stubPkg;
      wireLockCommand = false;
    };
  };

  minimalExpectedJson = {
    kiosk_outputs = [ ];
    pam_service = "nixlock";
    debug = false;
  };

  homeAssertions = [
    {
      name = "home-disabled-is-inert";
      ok =
        homeDisabled.home.packages == [ ]
        && homeDisabled.xdg.configFile == { }
        && homeDisabled.nixdesktop.session.idleAndLock.lockCommand == "swaylock"
        && failedAssertions homeDisabled == [ ];
    }
    {
      name = "home-minimal-defaults";
      ok =
        homeMinimal.home.packages == [ stubPkg ]
        && parsedConfig homeMinimal == minimalExpectedJson
        && homeMinimal.nixdesktop.session.idleAndLock.lockCommand == "clck"
        && homeMinimal.nixdesktop.session.idleAndLock.lockAfterSeconds == null
        && homeMinimal.nixdesktop.session.idleAndLock.suspendAfterSeconds == null
        && failedAssertions homeMinimal == [ ];
    }
    {
      name = "home-full-config-and-timeouts";
      ok =
        parsedConfig homeFull == {
          kiosk_outputs = [ "DP-3" ];
          kiosk_command = [ "example-board" ];
          pam_service = "swaylock";
          fingerprint_pam_service = "clck-fingerprint";
          debug = true;
          socket_path = "/run/user/1000/clck.sock";
          control_socket_path = "/run/user/1000/clck-control.sock";
          live_socket_path = "/run/user/1000/clck-live.sock";
        }
        && homeFull.nixdesktop.session.idleAndLock.lockCommand == "clck"
        && homeFull.nixdesktop.session.idleAndLock.lockAfterSeconds == 300
        && homeFull.nixdesktop.session.idleAndLock.suspendAfterSeconds == 600
        && failedAssertions homeFull == [ ];
    }
    {
      name = "home-lock-command-overridable";
      ok =
        homeOverridden.nixdesktop.session.idleAndLock.lockCommand == "other-locker"
        && failedAssertions homeOverridden == [ ];
    }
    {
      name = "home-standalone-without-nixdesktop";
      ok = failedAssertions homeStandalone == [ ] && parsedConfig homeStandalone == minimalExpectedJson;
    }
    {
      name = "home-wire-without-nixdesktop-asserts";
      ok = lib.any (a: lib.hasInfix "wireLockCommand" a.message) (
        failedAssertions homeWireWithoutNixdesktop
      );
    }
    {
      name = "home-wire-false-leaves-nixdesktop-untouched";
      ok =
        homeWireFalse.nixdesktop.session.idleAndLock.lockCommand == "swaylock"
        && homeWireFalse.nixdesktop.session.idleAndLock.lockAfterSeconds == null
        && failedAssertions homeWireFalse == [ ];
    }
    {
      name = "home-fingerprint-bad-prefix-asserts";
      ok = lib.any (a: lib.hasInfix "SESSION-2" a.message) (failedAssertions homeFpBadPrefix);
    }
    {
      name = "home-fingerprint-uppercase-asserts";
      ok = lib.any (a: lib.hasInfix "SESSION-2" a.message) (failedAssertions homeFpUppercase);
    }
    {
      name = "home-fingerprint-same-as-pam-asserts";
      ok = lib.any (a: lib.hasInfix "SESSION-2" a.message) (failedAssertions homeFpSameAsPam);
    }
    {
      name = "home-live-socket-collision-asserts";
      ok = lib.any (a: lib.hasInfix "KIOSKD-4" a.message) (failedAssertions homeLiveSocketCollision);
    }
    {
      name = "home-legacy-clck-alias";
      ok =
        (homeLegacy.xdg.configFile ? "clck/config.json")
        && parsedConfig homeLegacy == minimalExpectedJson
        && homeLegacy.warnings != [ ]
        && failedAssertions homeLegacy == [ ];
    }
  ];

  homeFailures = lib.filter (a: !a.ok) homeAssertions;
in
{
  eval-checks = pkgs.runCommand "clck-eval-checks" { } (
    if pamFailures == [ ] then
      "echo 'clck module eval checks passed (${toString (lib.length pamAssertions)})' > $out"
    else
      throw "clck eval checks failed: ${toString (map (a: a.name) pamFailures)}"
  );

  home-eval-checks = pkgs.runCommand "clck-home-eval-checks" { } (
    if homeFailures == [ ] then
      "echo 'clck home module eval checks passed (${toString (lib.length homeAssertions)})' > $out"
    else
      throw "clck home eval checks failed: ${toString (map (a: a.name) homeFailures)}"
  );
}
