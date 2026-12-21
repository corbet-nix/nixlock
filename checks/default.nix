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
#   - `system-manager-eval-checks` evaluates `modules/system-manager.nix`
#     through `lib.evalModules` against a minimal stub, verifying read-only
#     package intent, the fingerprint `pam.d` file, and `SESSION-2` assertions.
#   - `wrapper-check` builds `lib.mkSystemWrapper` wrappers in the sandbox and
#     executes one against a stub target.
#
# (AUTH-3, SESSION-2, and KIOSKD-4 are specified in corbet-libre/clck
# BEHAVIORS.md, the single source for behavior.)
#
# The locker's own behaviour (unit tests, kiosk wire protocol, headless
# acceptance) lives in corbet-libre/clck and runs in cargo CI there.
{
  pkgs,
  nixpkgs,
  libHelpers,
}:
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

  fpDefaults = evalPam { nixlock.pam.fingerprint.enable = true; };
  fpCustom = evalPam {
    nixlock.pam.fingerprint = {
      enable = true;
      service = "clck-fp_1";
      maxTries = 2;
      timeout = 25;
      enableFprintd = false;
    };
  };
  fpBadName = evalPam {
    nixlock.pam.fingerprint = {
      enable = true;
      service = "swaylock";
    };
  };
  fpSameAsPassword = evalPam {
    nixlock.pam = {
      enable = true;
      service = "clck-lock";
      fingerprint = {
        enable = true;
        service = "clck-lock";
      };
    };
  };
  # Eagerly build the evaluation so a type error on `timeout = 40` surfaces
  # here (deepSeq forces evaluation; a plain tryEval stays lazy).
  fpTimeout40 =
    let
      c = evalPam {
        nixlock.pam.fingerprint = {
          enable = true;
          timeout = 40;
        };
      };
    in
    builtins.tryEval (builtins.deepSeq c.security.pam.services.clck-fingerprint.text true);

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
    {
      name = "pam-fingerprint-absent-when-disabled";
      ok =
        !(disabled.security.pam.services ? clck-fingerprint) && disabled.services.fprintd.enable == false;
    }
    {
      name = "pam-fingerprint-enabled-defaults";
      ok =
        !(fpDefaults.security.pam.services ? nixlock)
        && (fpDefaults.security.pam.services ? clck-fingerprint)
        && fpDefaults.services.fprintd.enable == true
        && lib.hasInfix "/lib/security/pam_fprintd.so max-tries=1 timeout=30" fpDefaults.security.pam.services.clck-fingerprint.text
        && !(lib.hasInfix "pam_unix.so" fpDefaults.security.pam.services.clck-fingerprint.text)
        # A bare eval-config evaluation always carries unrelated
        # bootloader/fileSystems failures; only our own assertions count here.
        &&
          lib.filter (
            a: !a.assertion && lib.hasInfix "nixlock.pam.fingerprint" a.message
          ) fpDefaults.assertions == [ ];
    }
    {
      name = "pam-fingerprint-custom-and-no-fprintd";
      ok =
        fpCustom.services.fprintd.enable == false
        && (fpCustom.security.pam.services ? clck-fp_1)
        && lib.hasInfix "max-tries=2 timeout=25" fpCustom.security.pam.services.clck-fp_1.text
        &&
          lib.filter (a: !a.assertion && lib.hasInfix "nixlock.pam.fingerprint" a.message) fpCustom.assertions
          == [ ];
    }
    {
      name = "pam-fingerprint-bad-name-asserts";
      ok = lib.any (a: lib.hasInfix "SESSION-2" a.message) (
        lib.filter (a: !a.assertion) fpBadName.assertions
      );
    }
    {
      name = "pam-fingerprint-same-as-password-asserts";
      ok = lib.any (a: lib.hasInfix "nixlock.pam.fingerprint.service" a.message) (
        lib.filter (a: !a.assertion) fpSameAsPassword.assertions
      );
    }
    {
      name = "pam-fingerprint-timeout-40-throws";
      ok = !fpTimeout40.success;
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

  # --- system-manager plane -------------------------------------------------

  systemManagerStub = {
    options = {
      environment.etc = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule {
            options = {
              mode = lib.mkOption {
                type = lib.types.str;
                default = "";
              };
              text = lib.mkOption {
                type = lib.types.str;
                default = "";
              };
            };
          }
        );
        default = { };
      };
      assertions = lib.mkOption {
        type = lib.types.listOf lib.types.anything;
        default = [ ];
      };
    };
  };

  evalSm =
    extra:
    (lib.evalModules {
      modules = [
        systemManagerStub
        ../modules/system-manager.nix
        extra
      ];
    }).config;

  smDisabled = evalSm { };
  smInstallOnly = evalSm { nixlock.install.enable = true; };
  smFpDefaults = evalSm { nixlock.fingerprint.enable = true; };
  smFpCustom = evalSm {
    nixlock = {
      install.enable = true;
      fingerprint = {
        enable = true;
        service = "clck-bio";
        maxTries = 2;
        timeout = 20;
        installFprintd = false;
      };
    };
  };
  smFpBadName = evalSm {
    nixlock.fingerprint = {
      enable = true;
      service = "bad-name";
    };
  };
  smFpTimeout40 =
    let
      c = evalSm {
        nixlock.fingerprint = {
          enable = true;
          timeout = 40;
        };
      };
    in
    builtins.tryEval (builtins.deepSeq c.environment.etc."pam.d/clck-fingerprint".text true);
  smReadonlyArch = builtins.tryEval (
    evalSm { nixlock.archPackages = [ "other" ]; }.nixlock.archPackages
  );
  smReadonlyAur = builtins.tryEval (
    evalSm { nixlock.aurPackages = [ "other" ]; }.nixlock.aurPackages
  );

  smAssertions = [
    {
      name = "sm-disabled-is-inert";
      ok =
        smDisabled.nixlock.archPackages == [ ]
        && smDisabled.nixlock.aurPackages == [ ]
        && smDisabled.environment.etc == { }
        && lib.filter (a: !a.assertion) smDisabled.assertions == [ ];
    }
    {
      name = "sm-install-aur-only";
      ok =
        smInstallOnly.nixlock.aurPackages == [ "clck" ]
        && smInstallOnly.nixlock.archPackages == [ ]
        && smInstallOnly.environment.etc == { };
    }
    {
      name = "sm-fingerprint-defaults";
      ok =
        smFpDefaults.nixlock.archPackages == [ "fprintd" ]
        && smFpDefaults.nixlock.aurPackages == [ ]
        && (smFpDefaults.environment.etc ? "pam.d/clck-fingerprint")
        && smFpDefaults.environment.etc."pam.d/clck-fingerprint".mode == "0644"
        &&
          lib.hasInfix "auth required pam_fprintd.so max-tries=1 timeout=30"
            smFpDefaults.environment.etc."pam.d/clck-fingerprint".text
        && lib.filter (a: !a.assertion) smFpDefaults.assertions == [ ];
    }
    {
      name = "sm-fingerprint-no-fprintd-and-custom";
      ok =
        smFpCustom.nixlock.archPackages == [ ]
        && smFpCustom.nixlock.aurPackages == [ "clck" ]
        && (smFpCustom.environment.etc ? "pam.d/clck-bio")
        && lib.hasInfix "max-tries=2 timeout=20" smFpCustom.environment.etc."pam.d/clck-bio".text;
    }
    {
      name = "sm-fingerprint-bad-name-asserts";
      ok = lib.any (a: lib.hasInfix "SESSION-2" a.message) (
        lib.filter (a: !a.assertion) smFpBadName.assertions
      );
    }
    {
      name = "sm-fingerprint-timeout-40-throws";
      ok = !smFpTimeout40.success;
    }
    {
      name = "sm-readonly-arch-packages-throws";
      ok = !smReadonlyArch.success;
    }
    {
      name = "sm-readonly-aur-packages-throws";
      ok = !smReadonlyAur.success;
    }
  ];

  smFailures = lib.filter (a: !a.ok) smAssertions;

  # --- system-binary wrapper ------------------------------------------------

  stubTarget = pkgs.writeShellScript "stub-clck" ''printf "stub:%s\n" "$*"'';
  wrappedStub = libHelpers.mkSystemWrapper pkgs { path = "${stubTarget}"; };
  defaultWrapper = libHelpers.mkSystemWrapper pkgs { };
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

  system-manager-eval-checks = pkgs.runCommand "clck-system-manager-eval-checks" { } (
    if smFailures == [ ] then
      "echo 'clck system-manager module eval checks passed (${toString (lib.length smAssertions)})' > $out"
    else
      throw "clck system-manager eval checks failed: ${toString (map (a: a.name) smFailures)}"
  );

  wrapper-check = pkgs.runCommand "nixlock-wrapper-check" { } ''
    set -eu
    test -f "${defaultWrapper}/bin/clck"
    test -x "${defaultWrapper}/bin/clck"
    test ! -L "${defaultWrapper}/bin/clck"
    grep -F '/usr/bin/clck' "${defaultWrapper}/bin/clck"
    result=$("${wrappedStub}/bin/clck" -f --debug)
    test "$result" = 'stub:-f --debug' || { echo "unexpected wrapper output: $result" >&2; exit 1; }
    echo 'nixlock wrapper check passed' > $out
  '';
}
