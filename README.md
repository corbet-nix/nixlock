# clck nix wiring

<!-- ccid:security:begin (rendered by ccid render; do not edit by hand) -->
**Security and dependencies:** kept up to date automatically (Renovate, with OSV vulnerability alerts); updates are merged when their tests pass. See the [security policy](SECURITY.md).
<!-- ccid:security:end -->

Thin nix wiring for the clck Wayland session locker: a home-manager module for
the idle/lock command plus per-host config, and a NixOS module for its PAM
service. The locker itself -- lock screens, kiosk outputs, PAM auth, display
socket server -- is built and released from its own product repository,
[corbet-labs/clck](https://github.com/corbet-labs/clck). This repo builds
nothing.

## Quickstart

```nix
{
  inputs.clck.url = "github:corbet-nix/nixlock-corbet-ch";
}
# home configuration:
imports = [ inputs.clck.homeManagerModules.default ];

clck = {
  enable = true;
  package = pkgs.clck-bin;          # supplied from outside, e.g. an AUR wrapper
  kioskOutputs = [ "DP-3" ];        # this screen stays a live dashboard
  pamService   = "nixlock";         # permanent wire name, matches the NixOS module below
  # fingerprintPamService = "clck-fingerprint";  # optional: tried in parallel with the password
};
```

and the matching PAM service on the NixOS side:

```nix
imports = [ inputs.clck.nixosModules.pam ];
clck.pam.enable = true;             # registers security.pam.services.nixlock
```

The home module puts the package on PATH, renders
`$XDG_CONFIG_HOME/clck/config.json` from those options, and points the
session's idle/lock command at the bare locker name -- so swayidle locks with
`<name> -f` and nothing else changes. Per-host values live in `config.json`
because swayidle only ever appends `-f`.

## What lives where

- Product (locker, auth, kiosk socket, behavior contract): corbet-labs/clck,
  specified in its
  [`BEHAVIORS.md`](https://github.com/corbet-labs/clck/blob/main/BEHAVIORS.md) (`LOCK-*`, `KIOSK-*`, `DISPLAY-*`, `AUTH-*`,
  `SESSION-*`, `COMPAT-*`). Review that file instead of any code here when the
  question is "what is this allowed to do."
- This repo: `home/lock.nix` (options + config render + idle/lock wiring),
  `modules/pam.nix` (the `nixlock`-named PAM service), `checks/default.nix`
  (fail-closed eval assertions: the service appears when enabled, absent when
  not).

## Licence

Outbound licence is `MIT OR Apache-2.0`. See `LICENSE-MIT` and `LICENSE-APACHE`; every source file carries `SPDX-License-Identifier: MIT OR Apache-2.0`.
