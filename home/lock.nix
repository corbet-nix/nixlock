# SPDX-License-Identifier: MIT OR Apache-2.0
# clck on the home-manager plane: put the locker on PATH, render its per-host
# config.json, and wire it in as the session's idle/lock command.
#
# The binary itself is built and released from its own product repository
# (corbet-libre/clck) -- this module is only the thin wiring. `package` is
# supplied from outside (in production an AUR clck-bin wrapper, same shape as
# any other system-binary wrapper).
#
# WHY A CONFIG FILE AT ALL, INSTEAD OF CLI FLAGS. The fleet's idle daemon is
# swayidle, and swayidle invokes a locker as a black box: `<lockCommand> -f`,
# nothing more. It has no way to pass this host's kiosk output name, its content
# command, or its PAM service on that command line -- so every per-host VALUE
# has to reach the binary through a channel swayidle does not touch. That
# channel is `$XDG_CONFIG_HOME/clck/config.json`, rendered here from the
# options below. `-f` (COMPAT-1) stays the entire CLI surface.
#
# MECHANISM PUBLIC, VALUES PRIVATE. This module is the mechanism: it knows HOW
# to render the config and HOW to hand the lock command to the session. The
# real values -- which physical connector is the kiosk, what dashboard command
# feeds it -- are a host's own business and live in that host's own private
# configuration, not here. Everything in this file is either a neutral default or
# an example (`DP-3`, `cksk`); nothing names a real host, output, or command.
#
# Filename note: this file fills `nixlock.*` and is named for the lock role it
# wires, mirroring how a host's own `clck.nix` is named for the flake it
# consumes.
{
  lib,
  config,
  options,
  ...
}:
let
  cfg = config.nixlock;
  hasIdleAndLock =
    (options ? nixdesktop)
    && (options.nixdesktop ? session)
    && (options.nixdesktop.session ? idleAndLock);
  validFingerprintService = s: builtins.match "clck-[a-z0-9._-]+" s != null;
in
{
  imports = [ (lib.mkRenamedOptionModule [ "clck" ] [ "nixlock" ]) ];

  options.nixlock = {
    enable = lib.mkEnableOption "clck as this session's screen locker";

    package = lib.mkOption {
      type = lib.types.package;
      description = ''
        The clck package to run. Supplied from outside this repo -- clck is built
        and released from its own product repository (corbet-libre/clck), never here.
      '';
    };

    kioskOutputs = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "DP-3" ];
      description = ''
        Connector names of the outputs that stay a LIVE dashboard while every
        other output is a lock screen (product KIOSK-1, specified in
        corbet-libre/clck BEHAVIORS.md). These are wlroots connector names -- `DP-3`, `HDMI-A-1`, `eDP-1` -- the same spelling a
        compositor uses, and a fact about the socket on this host, so they are
        declared per host (a sibling project such as nixdisplay is where those
        names are catalogued; clck only consumes the string, with no flake
        input edge). Empty means every output is a lock screen -- a plain
        full-lock with no kiosk role, which is the swaylock-equivalent baseline.
      '';
    };

    kioskCommand = lib.mkOption {
      type = lib.types.nullOr (lib.types.listOf lib.types.str);
      default = null;
      example = [ "cksk" ];
      description = ''
        PLANNED (out-of-process content path, not wired in v1). An argv that
        produces frames for the kiosk outputs, for a dashboard that is a
        separate program in any language rather than in-process content.
        In v1 the kiosk content arrives over the display socket (cksk speaks it),
        so leaving this null is correct; it is rendered into config.json when set
        so a host can declare its intended dashboard ahead of the transport
        landing (open question #003 in the product's experiments ledger,
        corbet-libre/clck). A failed content command
        falls that output back to the lock screen (product KIOSK-2).
      '';
    };

    pamService = lib.mkOption {
      type = lib.types.str;
      default = "nixlock";
      description = ''
        The PAM service the locker authenticates against. Must match a
        `security.pam.services.<name>` on the host -- register it with this
        repo's own `nixosModules.pam` (`nixlock.pam.enable`, whose `service`
        defaults to "nixlock", the permanent wire name shared with the display
        socket). A name with no matching service fails
        closed, naming itself (product AUTH-3, specified in corbet-libre/clck
        BEHAVIORS.md).
      '';
    };

    fingerprintPamService = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "clck-fingerprint";
      description = ''
        OPTIONAL: a PAM service the locker tries IN PARALLEL with the password,
        for a fingerprint reader (product SESSION-2, specified in
        corbet-libre/clck BEHAVIORS.md). It must be a dedicated service that
        nothing else includes -- typically one line,
        `auth required pam_fprintd.so max-tries=1 timeout=30` -- declared by the
        host's own system plane; this module never writes /etc/pam.d. null, the
        default, renders nothing: the locker is password-only and its
        config.json is unchanged. The password always works either way; a
        missing or malformed service leaves the locker password-only.
      '';
    };

    debug = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Emit credential-blind locker lifecycle and PAM result events to stderr.
        The seated session's systemd user unit captures them in journald. The
        diagnostic stream never includes password content or length, key
        symbols, PAM prompts, or PAM message text. Keep this host-scoped and
        enable it only while diagnosing a locker problem.
      '';
    };

    wireLockCommand = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Whether to set the session's shared idle/lock command to the bare name
        `clck`. Default true, which is the fleet path: the session layer
        (nixdesktop) assembles swayidle as `clck -f` and re-shows the
        indicator with `pkill -USR1 clck`, both of which need the bare
        process name (COMPAT-1). This WRITES `nixdesktop.session.idleAndLock.
        lockCommand`, so it requires that module to be composed into the same
        home-manager evaluation; a consumer who runs clck standalone (no
        nixdesktop session layer, wiring swayidle by hand) sets this to false to
        avoid defining an option that then does not exist.
      '';
    };

    lockAfterSeconds = lib.mkOption {
      type = lib.types.nullOr lib.types.ints.positive;
      default = null;
      example = 300;
      description = ''
        Optional: forward an idle-to-lock timeout to the session layer
        (`nixdesktop.session.idleAndLock.lockAfterSeconds`). null -- the default
        -- leaves that module's own default untouched rather than silently
        overriding the host's idle policy from here. Only meaningful when
        `wireLockCommand` is true.
      '';
    };

    suspendAfterSeconds = lib.mkOption {
      type = lib.types.nullOr lib.types.ints.positive;
      default = null;
      example = 600;
      description = ''
        Optional: forward an idle-to-suspend timeout to the session layer
        (`nixdesktop.session.idleAndLock.suspendAfterSeconds`). null leaves that
        module's own default untouched. Only meaningful when `wireLockCommand`
        is true.
      '';
    };

    socketPath = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "/run/user/1000/clck.sock";
      description = ''
        Optional override for `socket_path` (the locker kiosk frame Unix
        socket). null, the default, omits the key from config.json and leaves
        `clck`'s default `$XDG_RUNTIME_DIR/clck.sock`.
      '';
    };

    controlSocketPath = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "/run/user/1000/clck-control.sock";
      description = ''
        Optional override for `control_socket_path` (the `clck kioskd` /
        `clck kiosk` control Unix socket). null, the default, omits the key
        from config.json and leaves `clck`'s default
        `$XDG_RUNTIME_DIR/clck-control.sock`.
      '';
    };

    liveSocketPath = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "/run/user/1000/clck-live.sock";
      description = ''
        Optional override for `live_socket_path` (the `clck kioskd` live frame
        Unix socket). null, the default, omits the key from config.json and
        leaves `clck`'s default `$XDG_RUNTIME_DIR/clck-live.sock`. Must not
        equal `socketPath` (product KIOSKD-4).
      '';
    };
  };

  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      {
        assertions = [
          {
            assertion = !cfg.wireLockCommand || hasIdleAndLock;
            message = ''
              nixlock.wireLockCommand is true, but nixdesktop.session.idleAndLock
              is not present in this home-manager evaluation. Import nixdesktop
              or set nixlock.wireLockCommand = false for standalone use.
            '';
          }
          {
            assertion = cfg.fingerprintPamService == null || validFingerprintService cfg.fingerprintPamService;
            message = ''
              nixlock.fingerprintPamService must match clck-[a-z0-9._-]+ (SESSION-2),
              got "${toString cfg.fingerprintPamService}".
            '';
          }
          {
            assertion =
              cfg.fingerprintPamService == null
              || lib.toLower cfg.pamService != lib.toLower cfg.fingerprintPamService;
            message = ''
              nixlock.fingerprintPamService must not equal nixlock.pamService
              (case-insensitively, SESSION-2): both resolve to "${cfg.pamService}".
            '';
          }
          {
            assertion =
              cfg.socketPath == null || cfg.liveSocketPath == null || cfg.liveSocketPath != cfg.socketPath;
            message = ''
              nixlock.liveSocketPath must not equal nixlock.socketPath (KIOSKD-4):
              both are "${toString cfg.socketPath}".
            '';
          }
        ];

        # The binary on PATH -- supplied from outside (an AUR wrapper in production).
        # swayidle, `pkill`, and a compositor keybind all invoke it by a bare name;
        # that name is `clck`, the single product name.
        home.packages = [ cfg.package ];

        # The value channel swayidle cannot reach (see the header). Keys match the
        # default binary's Config: kiosk_outputs, pam_service, debug, and (only
        # when set) kiosk_command, fingerprint_pam_service, socket_path,
        # control_socket_path, and live_socket_path -- "only when set" keeps
        # every host that does not opt in byte-for-byte unchanged. `username` is
        # intentionally omitted -- the binary derives the current user itself,
        # and pinning it here would be a value this module has no business
        # asserting.
        xdg.configFile."clck/config.json".text = builtins.toJSON (
          {
            kiosk_outputs = cfg.kioskOutputs;
            pam_service = cfg.pamService;
            debug = cfg.debug;
          }
          // lib.optionalAttrs (cfg.kioskCommand != null) {
            kiosk_command = cfg.kioskCommand;
          }
          // lib.optionalAttrs (cfg.fingerprintPamService != null) {
            fingerprint_pam_service = cfg.fingerprintPamService;
          }
          // lib.optionalAttrs (cfg.socketPath != null) {
            socket_path = cfg.socketPath;
          }
          // lib.optionalAttrs (cfg.controlSocketPath != null) {
            control_socket_path = cfg.controlSocketPath;
          }
          // lib.optionalAttrs (cfg.liveSocketPath != null) {
            live_socket_path = cfg.liveSocketPath;
          }
        );
      }

      # The session wiring, guarded so clck does not force nixdesktop on a
      # standalone consumer (see `wireLockCommand`). `mkDefault` so a host that
      # deliberately runs some other locker for one session can still override the
      # command without a conflict.
      (lib.optionalAttrs hasIdleAndLock (
        lib.mkIf cfg.wireLockCommand (
          lib.mkMerge [
            { nixdesktop.session.idleAndLock.lockCommand = lib.mkDefault "clck"; }

            # Only touch the timeouts when the consumer actually stated one here --
            # otherwise nixdesktop's own idle policy defaults stand (no silent
            # override of the host's power/lock behaviour from the locker module).
            (lib.mkIf (cfg.lockAfterSeconds != null) {
              nixdesktop.session.idleAndLock.lockAfterSeconds = cfg.lockAfterSeconds;
            })
            (lib.mkIf (cfg.suspendAfterSeconds != null) {
              nixdesktop.session.idleAndLock.suspendAfterSeconds = cfg.suspendAfterSeconds;
            })
          ]
        )
      ))
    ]
  );
}
