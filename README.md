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
| `checks.x86_64-linux.eval-checks` | Evaluation assertions from `checks/default.nix`. |
| `formatter.x86_64-linux` | `nixfmt-rfc-style`. |

`supportedSystems` contains only `x86_64-linux`. The flake declares no
`packages`, `lib`, `apps`, `devShells` or `overlays` outputs.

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

With `nixlock.enable = true` the module:

- adds `nixlock.package` to `home.packages`;
- writes `$XDG_CONFIG_HOME/clck/config.json` with the keys `kiosk_outputs`,
  `pam_service` and `debug`, plus `kiosk_command` and
  `fingerprint_pam_service` when those options are non-null;
- when `nixlock.wireLockCommand` is true (the default), sets
  `nixdesktop.session.idleAndLock.lockCommand` to `mkDefault "clck"`, and sets
  `nixdesktop.session.idleAndLock.lockAfterSeconds` or
  `suspendAfterSeconds` only when the corresponding option is non-null.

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

The old paths `clck.*` and `clck.pam.*` still work and warn when used (via `lib.mkRenamedOptionModule`); please move to `nixlock.*` / `nixlock.pam.*`.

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
  };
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

The flake exports one check per system, `checks.x86_64-linux.eval-checks`, built
by `checks/default.nix`. It evaluates a NixOS configuration with
`nixpkgs`' `nixos/lib/eval-config.nix`, importing `modules/pam.nix`, and asserts
two rendered facts:

| Assertion | Verifies |
| --- | --- |
| `pam-service-present-when-enabled` | `security.pam.services.nixlock` exists when `nixlock.pam.enable = true`. |
| `pam-service-absent-when-disabled` | `security.pam.services.nixlock` does not exist when the module is not enabled. |

The check writes a marker file when both assertions hold and throws when either
fails. It covers only the NixOS module; the home-manager module needs the
home-manager module system, which this flake does not input, so its rendered
`config.json` is not evaluated here.

Local runs are described by the flake, not performed by this document:

```sh
nix flake check
# or, for the single check:
nix build .#checks.x86_64-linux.eval-checks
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
