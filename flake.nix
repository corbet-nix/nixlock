# SPDX-License-Identifier: MIT OR Apache-2.0
{
  description = "Thin nix wiring for the clck Wayland session locker (built and released from corbet-libre/clck): a home-manager module for the idle/lock command plus per-host config, and a NixOS module for its PAM service.";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs =
    { self, nixpkgs }:
    let
      lib = nixpkgs.lib;
      # x86_64-linux only, and narrow ON PURPOSE. Declaring aarch64 here made CI a lie waiting to
      # happen: `nix flake check` without `--all-systems` silently evaluates only the runner's own
      # system and exits 0, so the extra platform reads as covered while nothing ever built it. And
      # it genuinely cannot be built from a normal runner -- `nix build .#checks.aarch64-linux.
      # eval-checks` on x86_64 fails outright with "platform mismatch", so the strict form would
      # simply be red. No host on this fleet is aarch64 either.
      #
      # Narrow the claim rather than weaken the check: the same call this repo's own
      # `the_socket_module_has_no_route_to_authentication_or_unlock` makes about coverage.
      supportedSystems = [ "x86_64-linux" ];
      forAllSystems = lib.genAttrs supportedSystems;
      pkgsFor = system: import nixpkgs { inherit system; };
    in
    {
      # ---------------------------------------------------------------
      # The lock screen the fleet's swayidle actually invokes. A home-manager
      # module that puts the locker on PATH, renders its per-host config.json
      # from options (which outputs are kiosk, an optional out-of-process
      # content command, the PAM service name), and points the shared idle/lock
      # command at the bare locker name. The binary itself is built and released
      # from its own product repository (corbet-libre/clck) -- this repo builds
      # nothing anymore. `.default` aliases it because it is the only module in
      # its class and therefore genuinely primary (family contract R6).
      # ---------------------------------------------------------------
      homeManagerModules.lock = ./home/lock.nix;
      homeManagerModules.default = self.homeManagerModules.lock;

      # The one NixOS-plane concern: the `nixlock`-named PAM service the unprivileged
      # locker authenticates the current user against (unix_chkpwd does the
      # privileged shadow read; see the module's own header). A separate module
      # with no `.default` -- it is a different plane from the home-manager
      # locker and pairs with it by option VALUE (the shared service name),
      # never by a flake input edge (R4).
      nixosModules.pam = ./modules/pam.nix;

      # The system plane for a non-NixOS Arch host managed by system-manager:
      # read-only Arch/AUR package intent plus the dedicated fingerprint PAM
      # service file. Zero flake input edge to any Arch package repository --
      # the consuming host wires `nixlock.archPackages` / `nixlock.aurPackages`
      # into its own package plane.
      systemManagerModules.nixlock = ./modules/system-manager.nix;
      systemManagerModules.default = self.systemManagerModules.nixlock;

      # Small shared helpers. `mkSystemWrapper` wraps a system-installed clck
      # binary as a real package (no dangling symlink).
      lib = import ./lib/wrapper.nix;

      # Eval-time assertions on both modules' RENDERED values -- the class of bug
      # `nix flake check` never catches on its own, since it only type-checks
      # that a `*Modules` entry IS a module and then never evaluates it. See
      # checks/default.nix for exactly which rendered facts it asserts on both
      # modules/pam.nix (eval-checks) and home/lock.nix (home-eval-checks). The
      # locker's own behaviour (unit tests, wire protocol, headless acceptance)
      # lives in its product repository corbet-libre/clck and runs in cargo CI
      # there; this repo asserts wiring only. CI is configured in .ci/ccid.toml
      # and .forgejo/workflows/ci.yml.
      checks = forAllSystems (
        system:
        import ./checks {
          pkgs = pkgsFor system;
          nixpkgs = nixpkgs.outPath;
          libHelpers = self.lib;
        }
      );

      formatter = forAllSystems (system: (pkgsFor system).nixfmt);
    };
}
