# nixlock

<!-- ccid:security:begin (rendered by ccid render; do not edit by hand) -->
**Security and dependencies:** watched by Renovate (with OSV vulnerability alerts); an update is merged only when its tests pass. See the [security policy](SECURITY.md).
<!-- ccid:security:end -->

Nix wiring for the `clck` Wayland session locker, one concern in the `nix*`
fleet of repositories. The repository provides a home-manager module that
installs a supplied `clck` package, renders the locker's per-host
`config.json`, and optionally sets the session idle/lock command, and a NixOS
module that registers the PAM service the unprivileged locker authenticates
against. The locker itself -- lock screens, kiosk outputs, the display socket,
authentication -- is built and released from its own product repository,
[clck](https://git.corbet.ch/corbet-libre/clck). This repository contains no locker source and declares no
`packages` output.

## Flake outputs

| Output | Value |
| --- | --- |
| `homeManagerModules.lock` | `home/lock.nix`, the home-manager locker module. |
| `homeManagerModules.default` | Alias of `homeManagerModules.lock`. |
| `nixosModules.pam` | `modules/pam.nix`, the NixOS PAM module. |
| `systemManagerModules.nixlock` | `modules/system-manager.nix`, the system-manager module for non-NixOS Arch hosts. |
| `systemManagerModules.default` | Alias of `systemManagerModules.nixlock`. |
| `lib.mkSystemWrapper` | `lib/wrapper.nix`, wraps a system-installed binary as a package. |
| `checks.x86_64-linux.eval-checks` | NixOS PAM module evaluation assertions from `checks/default.nix`. |
| `checks.x86_64-linux.home-eval-checks` | Home-manager module evaluation assertions from `checks/default.nix`. |
| `checks.x86_64-linux.system-manager-eval-checks` | System-manager module evaluation assertions from `checks/default.nix`. |
| `checks.x86_64-linux.wrapper-check` | Sandbox build and execution check for `lib.mkSystemWrapper`. |
| `formatter.x86_64-linux` | `nixfmt`. |

`supportedSystems` contains only `x86_64-linux`. The flake exports `lib` and
`systemManagerModules`; it declares no `packages`, `apps`, `devShells` or
`overlays` outputs.

## Options

### Home-manager module (`home/lock.nix`, namespace `nixlock`)

| Option | Type | Default | Purpose |
| --- | --- | --- | --- |
| `nixlock.enable` | boolean | `false` | Enable the locker wiring. |
| `nixlock.package` | package | none (required) | The `clck` derivation to install; supplied from outside this repository. |
| `nixlock.kioskOutputs` | list of strings | `[ ]` | Connector names that stay live dashboards; empty means every output is a lock screen. |
| `nixlock.kioskCommand` | null or list of strings | `null` | Planned out-of-process kiosk content argv; rendered as `kiosk_command` only when set. |
| `nixlock.pamService` | string | `"nixlock"` | PAM service the locker authenticates against; rendered as `pam_service`. |
| `nixlock.fingerprintPamService` | null or string | `null` | Optional second PAM service tried in parallel; rendered only when set. |
| `nixlock.debug` | boolean | `false` | Emit credential-blind lifecycle and PAM result events to stderr; rendered as `debug`. |
| `nixlock.wireLockCommand` | boolean | `true` | Set `nixdesktop.session.idleAndLock.lockCommand` to `clck`. |
| `nixlock.lockAfterSeconds` | null or positive integer | `null` | Forward an idle-to-lock timeout to `nixdesktop`; used only when `wireLockCommand` is true. |
| `nixlock.suspendAfterSeconds` | null or positive integer | `null` | Forward an idle-to-suspend timeout to `nixdesktop`; used only when `wireLockCommand` is true. |
| `nixlock.socketPath` | null or string | `null` | Optional override for `socket_path` (kiosk frame Unix socket); omitted when null. |
| `nixlock.controlSocketPath` | null or string | `null` | Optional override for `control_socket_path` (`clck kioskd` / `clck kiosk` control socket); omitted when null. |
| `nixlock.liveSocketPath` | null or string | `null` | Optional override for `live_socket_path` (`clck kioskd` live frame socket); omitted when null. |

With `nixlock.enable = true` the module:

- adds `nixlock.package` to `home.packages`;
- writes `$XDG_CONFIG_HOME/clck/config.json` with the keys `kiosk_outputs`,
  `pam_service` and `debug`, plus `kiosk_command`, `fingerprint_pam_service`,
  `socket_path`, `control_socket_path` and `live_socket_path` only when those
  options are non-null;
- when `nixlock.wireLockCommand` is true (the default) and
  `nixdesktop.session.idleAndLock` exists in the evaluation, sets
  `nixdesktop.session.idleAndLock.lockCommand` to `mkDefault "clck"`, and sets
  `nixdesktop.session.idleAndLock.lockAfterSeconds` or
  `suspendAfterSeconds` only when the corresponding option is non-null;
- enforces eval-time assertions:
  - `nixlock.wireLockCommand = true` requires `nixdesktop.session.idleAndLock`
    to be present (standalone consumers without `nixdesktop` must set
    `nixlock.wireLockCommand = false`);
  - `nixlock.fingerprintPamService`, when set, must match `clck-[a-z0-9._-]+`
    and must differ from `nixlock.pamService` case-insensitively (`SESSION-2`);
  - `nixlock.liveSocketPath`, when both it and `nixlock.socketPath` are set,
    must not equal `nixlock.socketPath` (`KIOSKD-4`).

### NixOS module (`modules/pam.nix`, namespace `nixlock.pam`)

| Option | Type | Default | Purpose |
| --- | --- | --- | --- |
| `nixlock.pam.enable` | boolean | `false` | Register the locker's PAM service. |
| `nixlock.pam.service` | string | `"nixlock"` | Name to register under `security.pam.services`; must match `nixlock.pamService`. |

With `nixlock.pam.enable = true` the module sets
`security.pam.services.<service> = { unixAuth = true; startSession = false; }`.
`pam_unix` performs the password check through the setuid `unix_chkpwd` helper;
the locker itself runs unprivileged and never reads `/etc/shadow`. The service
has no password stack and no second factor.

| Option | Type | Default | Purpose |
| --- | --- | --- | --- |
| `nixlock.pam.fingerprint.enable` | boolean | `false` | Register the dedicated fingerprint PAM service (SESSION-2, tried in parallel with the password). |
| `nixlock.pam.fingerprint.service` | string | `"clck-fingerprint"` | Dedicated service name; must match `clck-[a-z0-9._-]+` and differ from `nixlock.pam.service`. |
| `nixlock.pam.fingerprint.maxTries` | positive integer | `1` | Finger attempts per unlock try (`max-tries=`). |
| `nixlock.pam.fingerprint.timeout` | integer 1–39 | `30` | Seconds to wait for a finger (`timeout=`); strictly under clck's 40 s deadline. |
| `nixlock.pam.fingerprint.enableFprintd` | boolean | `true` | Enable `services.fprintd` on this host. |

With `nixlock.pam.fingerprint.enable = true` the module registers a dedicated
service whose file is a single rule --
`auth required <fprintd>/lib/security/pam_fprintd.so max-tries=<n> timeout=<s>` --
with `unixAuth = false`, `fprintAuth = false` and `startSession = false`, so no
`pam_unix`, password, or session stack is emitted. It also enables
`services.fprintd` unless `enableFprintd` is false. The service is dedicated
to clck alone (SESSION-2); pair it with `nixlock.fingerprintPamService` on the
home side.

The old paths `clck.*` and `clck.pam.*` still work and warn when used (via `lib.mkRenamedOptionModule`); please move to `nixlock.*` / `nixlock.pam.*`.

### System-manager module (`modules/system-manager.nix`, namespace `nixlock`)

For a non-NixOS Arch/CachyOS host managed by `system-manager`. This module
declares package *intent* only: it publishes read-only lists for the consuming
host to wire into its own Arch package plane. There is no flake input edge to
any Arch package repository.

| Option | Type | Default | Purpose |
| --- | --- | --- | --- |
| `nixlock.install.enable` | boolean | `false` | Declare the AUR `clck` package (links the system libpam). |
| `nixlock.fingerprint.enable` | boolean | `false` | Declare the dedicated fingerprint PAM service file and fprintd intent. |
| `nixlock.fingerprint.service` | string | `"clck-fingerprint"` | Dedicated service name; must match `clck-[a-z0-9._-]+`. |
| `nixlock.fingerprint.maxTries` | positive integer | `1` | Finger attempts per unlock try (`max-tries=`). |
| `nixlock.fingerprint.timeout` | integer 1–39 | `30` | Seconds to wait for a finger (`timeout=`); strictly under clck's 40 s deadline. |
| `nixlock.fingerprint.installFprintd` | boolean | `true` | Include `fprintd` in `nixlock.archPackages`. |
| `nixlock.archPackages` | list of strings (read-only) | `[]` or `[ "fprintd" ]` | Arch package intent for `nixarch.packages.pacman`. |
| `nixlock.aurPackages` | list of strings (read-only) | `[]` or `[ "clck" ]` | AUR package intent for `nixarch.packages.aur`. |

With `nixlock.fingerprint.enable = true` the module declares
`environment.etc."pam.d/<service>"` with `mode = "0644"` and a single rule --
`auth required pam_fprintd.so max-tries=<n> timeout=<s>` (root-owned, readable
by the unprivileged locker, not writable by group or others). Both intent
lists are read-only: consumer overrides throw at evaluation time.

```nix
{ config, ... }:
{
  imports = [ inputs.nixlock.systemManagerModules.default ];

  nixlock = {
    install.enable = true;
    fingerprint.enable = true;
  };

  nixarch.packages.pacman = config.nixlock.archPackages;
  nixarch.packages.aur = config.nixlock.aurPackages;
}
```

## Usage

Add the flake as an input:

```nix
{
  inputs.nixlock.url = "git+https://git.corbet.ch/corbet-nix/nixlock-corbet-ch.git";
}
```

Home-manager side. `nixlock.package` has no default, so a derivation providing
the `clck` binary must be supplied:

```nix
{ inputs, ... }:
let
  # A derivation providing the clck binary, built outside this repository.
  clckPackage = myClckPackage;
in
{
  imports = [ inputs.nixlock.homeManagerModules.default ];

  nixlock = {
    enable = true;
    package = clckPackage;
    kioskOutputs = [ "DP-3" ];
    pamService = "nixlock";
    # fingerprintPamService = "clck-fingerprint";
    # debug = true;
    # Set to false when no nixdesktop session layer is present in this evaluation.
    # wireLockCommand = false;
  };
}
```

Matching NixOS side:

```nix
{ inputs, ... }:
{
  imports = [ inputs.nixlock.nixosModules.pam ];

  nixlock.pam = {
    enable = true;
    service = "nixlock"; # must equal nixlock.pamService on the home side
    # fingerprint = {
    #   enable = true;
    #   service = "clck-fingerprint"; # must equal nixlock.fingerprintPamService
    # };
  };
}
```

On a non-NixOS Arch host the locker runs as the system binary
(`/usr/bin/clck`, linked against the host's `/usr/lib/libpam.so.0`). Wrap it as
a real package with `lib.mkSystemWrapper` -- a shell script that execs the
system binary, never a dangling symlink:

```nix
{ inputs, pkgs, ... }:
{
  nixlock.package = inputs.nixlock.lib.mkSystemWrapper pkgs { };
  # defaults: path = "/usr/bin/clck", name = "clck"
}
```

The default `nixlock.wireLockCommand = true` writes the option
`nixdesktop.session.idleAndLock.lockCommand`. That option must exist in the
same home-manager evaluation, which means `nixdesktop` must be composed there.
A consumer that runs the locker without `nixdesktop` and wires its idle daemon
by hand sets `nixlock.wireLockCommand = false`.

## Integration with sibling repositories

- This flake's only input is `nixpkgs` (`nixos-unstable`). It takes no `nix*`
  family repository as a flake input.
- No sibling `nix*` repository lists this repository as a flake input.
- The home-manager module couples to `nixdesktop` by option value
  (`nixdesktop.session.idleAndLock.*`), not by a flake input edge.
- The two modules in this repository couple by option value: `nixlock.pamService`
  on the home side and `nixlock.pam.service` on the NixOS side both default to
  `"nixlock"`, and both must name the same service.
- `nixlock.kioskOutputs` values are connector names of the host. The module only
  consumes the strings; it has no flake input edge to a repository that
  catalogues them.
- The locker binary, its behaviour contract (`BEHAVIORS.md`) and its own tests
  live in the locker's own product repository
  ([clck](https://git.corbet.ch/corbet-libre/clck)); this repository has no
  flake input edge to it.

## Checks and tests

The flake exports four checks per system, built by `checks/default.nix` with no
extra flake inputs.

`checks.x86_64-linux.eval-checks` evaluates a NixOS configuration with
`nixpkgs`' `nixos/lib/eval-config.nix`, importing `modules/pam.nix`, and asserts
eleven rendered facts:

| Assertion | Verifies |
| --- | --- |
| `pam-service-present-when-enabled` | `security.pam.services.nixlock` exists when `nixlock.pam.enable = true`. |
| `pam-service-attributes-when-enabled` | `unixAuth == true` and `startSession == false` on the registered service. |
| `pam-service-absent-when-disabled` | `security.pam.services.nixlock` does not exist when the module is not enabled. |
| `pam-custom-service-name` | `nixlock.pam.service = "custom-lock"` registers `custom-lock` and not `nixlock`. |
| `pam-legacy-clck-alias` | `clck.pam.enable = true` still registers `nixlock` and emits a warning. |
| `pam-fingerprint-absent-when-disabled` | No `clck-fingerprint` service and `services.fprintd.enable == false` by default. |
| `pam-fingerprint-enabled-defaults` | Fingerprint-only enable registers the dedicated service with `max-tries=1 timeout=30`, enables fprintd, and emits no `pam_unix.so`. |
| `pam-fingerprint-custom-and-no-fprintd` | Custom service name/tries/timeout registers correctly with `enableFprintd = false`. |
| `pam-fingerprint-bad-name-asserts` | A non-`clck-` service name triggers the SESSION-2 assertion. |
| `pam-fingerprint-same-as-password-asserts` | Fingerprint service equal to the password service asserts. |
| `pam-fingerprint-timeout-40-throws` | `timeout = 40` fails type-checking. |

`checks.x86_64-linux.home-eval-checks` evaluates `home/lock.nix` with
`lib.evalModules` against a minimal Home Manager stub (and an optional
`nixdesktop` stub), asserting twelve facts:

| Assertion | Verifies |
| --- | --- |
| `home-disabled-is-inert` | With `enable = false`, no packages or config file are added and `lockCommand` is untouched. |
| `home-minimal-defaults` | Default enabled config writes only `kiosk_outputs`, `pam_service`, and `debug` and sets `lockCommand = "clck"`. |
| `home-full-config-and-timeouts` | Setting optional fields (including socket paths) and timeouts renders all keys and forwards timeouts. |
| `home-lock-command-overridable` | Host `lockCommand` overrides the module's `mkDefault "clck"`. |
| `home-standalone-without-nixdesktop` | Standalone evaluation without `nixdesktop` succeeds when `wireLockCommand = false`. |
| `home-wire-without-nixdesktop-asserts` | Standalone evaluation with `wireLockCommand = true` triggers the `wireLockCommand` assertion. |
| `home-wire-false-leaves-nixdesktop-untouched` | `wireLockCommand = false` leaves `lockCommand` and `lockAfterSeconds` untouched even when timeouts are set. |
| `home-fingerprint-bad-prefix-asserts` | `fingerprintPamService` without the `clck-` prefix triggers `SESSION-2`. |
| `home-fingerprint-uppercase-asserts` | `fingerprintPamService` with uppercase characters triggers `SESSION-2`. |
| `home-fingerprint-same-as-pam-asserts` | `fingerprintPamService` matching `pamService` triggers `SESSION-2`. |
| `home-live-socket-collision-asserts` | Equal `socketPath` and `liveSocketPath` trigger `KIOSKD-4`. |
| `home-legacy-clck-alias` | `clck.*` still renders `config.json` and emits a warning. |

`checks.x86_64-linux.system-manager-eval-checks` evaluates
`modules/system-manager.nix` with `lib.evalModules` against a minimal stub,
asserting eight facts:

| Assertion | Verifies |
| --- | --- |
| `sm-disabled-is-inert` | Defaults publish no packages, no `pam.d` file, and no failed assertions. |
| `sm-install-aur-only` | `install.enable` publishes `[ "clck" ]` as AUR intent only. |
| `sm-fingerprint-defaults` | Fingerprint enable publishes `[ "fprintd" ]`, a mode-0644 `pam.d/clck-fingerprint` with `max-tries=1 timeout=30`. |
| `sm-fingerprint-no-fprintd-and-custom` | Custom service/tries/timeout with `installFprintd = false`. |
| `sm-fingerprint-bad-name-asserts` | A non-`clck-` service name triggers the SESSION-2 assertion. |
| `sm-fingerprint-timeout-40-throws` | `timeout = 40` fails type-checking. |
| `sm-readonly-arch-packages-throws` | Consumer override of `nixlock.archPackages` throws. |
| `sm-readonly-aur-packages-throws` | Consumer override of `nixlock.aurPackages` throws. |

`checks.x86_64-linux.wrapper-check` builds `lib.mkSystemWrapper` wrappers in
the sandbox: the default wrapper is a real executable (not a symlink) that
execs `/usr/bin/clck`, and a wrapper around a stub target forwards its
arguments (`-f --debug`) correctly.

Each check writes a marker file when all of its assertions hold and throws when
any fails.

Local runs are described by the flake, not performed by this document:

```sh
nix flake check
# or, for individual checks:
nix build .#checks.x86_64-linux.eval-checks .#checks.x86_64-linux.home-eval-checks .#checks.x86_64-linux.system-manager-eval-checks .#checks.x86_64-linux.wrapper-check
```

CI is configured in `.ci/ccid.toml`, run through the Forgejo Actions adapter
`.forgejo/workflows/ci.yml`, and executed by `.ci/run-cached.sh`. The `verify`
job selects the `native`, `list` and `all-systems` check selections;
`.ci/ccid.toml` also defines an `eval` selection, which `run-cached.sh` accepts
in the selection list. The script runs `ccid render --check`, checks
`nix flake metadata --no-update-lock-file`, then runs `ccid cached --check` for
each selected check and asserts that each result file is non-empty. Results are
reused by content key across runs.

## Licence

Outbound licence is `MIT OR Apache-2.0`. See `LICENSE-MIT` and `LICENSE-APACHE`; every source file carries `SPDX-License-Identifier: MIT OR Apache-2.0`.
