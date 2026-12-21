# SPDX-License-Identifier: MIT OR Apache-2.0
# Wrap a system-installed clck binary (e.g. /usr/bin/clck on Arch, linked against the
# host's /usr/lib/libpam.so.0) as a real Home Manager package without a dangling symlink
# that trips stdenv's check.
{
  mkSystemWrapper =
    pkgs:
    {
      path ? "/usr/bin/clck",
      name ? "clck",
    }:
    pkgs.writeShellScriptBin name ''
      exec ${pkgs.lib.escapeShellArg path} "$@"
    '';
}
