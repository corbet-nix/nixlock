# SPDX-License-Identifier: MIT OR Apache-2.0
# clck's PAM service, on the NixOS plane.
#
# THE PRIVILEGE MODEL, in one paragraph. clck runs entirely UNPRIVILEGED: it
# is an ordinary Wayland client with no setuid bit and no capabilities. It
# cannot read /etc/shadow and never tries to. Authentication goes through PAM's
# pam_unix auth+account stack, and the ONE privileged step -- reading the shadow
# hash to verify a password -- is delegated to `unix_chkpwd`, the small setuid
# helper pam_unix execs for exactly this and which every other PAM consumer on
# the host already relies on. So the code that runs as root is unix_chkpwd
# (audited, shared, tiny), never the locker painting pixels next to an
# unlocked-looking screen. Giving clck its OWN named PAM service rather than
# borrowing `login` or `swaylock` is what makes that boundary declarable and
# auditable: the service a lock screen authenticates against is a fixed name
# the host operator can read exactly what policy the lock uses. That name stays
# "nixlock" -- the permanent wire name shared with the display socket, never
# renamed with the binary.
#
# This is the whole NixOS-plane surface of the locker. Everything else the fleet
# needs -- the binary on PATH, the per-host config.json, the idle/lock command
# wiring -- is the home-manager module (home/lock.nix); the two pair by the
# shared service NAME (`service` here, `pamService` there, both defaulting to
# "nixlock"), never by a flake input.
{
  pkgs,
  lib,
  config,
  ...
}:
let
  cfg = config.nixlock.pam;
  fp = cfg.fingerprint;
in
{
  imports = [ (lib.mkRenamedOptionModule [ "clck" "pam" ] [ "nixlock" "pam" ]) ];

  options.nixlock.pam = {
    enable = lib.mkEnableOption ''
      the locker PAM service -- a plain unix auth+account stack the
      unprivileged locker authenticates the current user against
    '';

    service = lib.mkOption {
      type = lib.types.str;
      default = "nixlock";
      description = ''
        The PAM service name to register under `security.pam.services`. It MUST
        match the home-manager locker's `nixlock.pamService` (whose own default
        is also "nixlock") and the default binary's `pam_service` config key: a
        locker that opens a PAM handle for a service name no
        `security.pam.services.<name>` defines fails closed, naming the missing
        service (product AUTH-3, specified in corbet-libre/clck BEHAVIORS.md) -- it never silently falls back to
        `login` or `other`. Override only to run more than one
        differently-configured clck service on a single host.
      '';
    };

    fingerprint = {
      enable = lib.mkEnableOption "the dedicated clck fingerprint PAM service (SESSION-2, parallel with the password)";

      service = lib.mkOption {
        type = lib.types.str;
        default = "clck-fingerprint";
        description = ''
          The dedicated fingerprint PAM service name to register under
          `security.pam.services` (SESSION-2 contract: it must match
          `clck-[a-z0-9._-]+`, lowercase, and differ from
          `nixlock.pam.service`). This service is dedicated to clck alone;
          nothing else may include it.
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

      enableFprintd = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Enable `services.fprintd` on this NixOS host. Set to false when
          fprintd is provided by another module or plane.
        '';
      };
    };
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.enable {
      # A default unix auth + account service, nothing more. pam_unix does the
      # password check via the setuid unix_chkpwd helper (see the header); the
      # NixOS pam-service defaults already give auth and account through
      # pam_unix, which is exactly and only what a screen lock needs.
      #
      #   - unixAuth = true  -- the password IS the unix password (the point).
      #   - startSession = false -- unlocking a screen RESUMES a session that
      #     already holds its credentials; it does not establish a new login
      #     session, so there is no session/setcred stack to run.
      #
      # Deliberately no password module (a lock screen never CHANGES a password)
      # and deliberately no second factor: this estate designs low-friction
      # single-factor gates on its own services, and a screen lock is the
      # canonical one.
      security.pam.services.${cfg.service} = {
        unixAuth = true;
        startSession = false;
      };
    })

    (lib.mkIf fp.enable {
      assertions = [
        {
          assertion = builtins.match "clck-[a-z0-9._-]+" fp.service != null;
          message = ''
            nixlock.pam.fingerprint.service must match clck-[a-z0-9._-]+
            (SESSION-2 dedicated clck- lowercase naming), got "${fp.service}".
          '';
        }
        {
          assertion = (!cfg.enable) || (lib.toLower cfg.service != fp.service);
          message = ''
            nixlock.pam.fingerprint.service must not equal nixlock.pam.service
            (both resolve to "${cfg.service}"): the fingerprint service is
            dedicated to clck alone and tried in parallel with the password.
          '';
        }
      ];

      services.fprintd.enable = lib.mkIf fp.enableFprintd true;

      # Setting `text` with `unixAuth = false`, `fprintAuth = false` and
      # `startSession = false` emits ONLY the single pam_fprintd.so auth rule
      # using the NixOS store path, with no pam_unix, password, or session stack.
      security.pam.services.${fp.service} = {
        unixAuth = false;
        fprintAuth = false;
        startSession = false;
        text = ''
          # clck's dedicated fingerprint unlock, tried in parallel with the password service.
          # Used by clck only; include nowhere else.
          auth required ${pkgs.fprintd}/lib/security/pam_fprintd.so max-tries=${toString fp.maxTries} timeout=${toString fp.timeout}
        '';
      };
    })
  ];
}
