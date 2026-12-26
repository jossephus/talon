{
  inputs = {
    nixpkgs.url = "nixpkgs/nixos-unstable";
    flake-utils.url = "github:numtide/flake-utils";
    zig.url = "github:mitchellh/zig-overlay";
  };

  outputs = {
    nixpkgs,
    flake-utils,
    zig,
    ...
  }:
    flake-utils.lib.eachDefaultSystem (
      system: let
        overlays = [
          (final: prev: {
            zigpkgs = zig.packages.${system};
          })
        ];
        pkgs = import nixpkgs {
          inherit overlays system;
        };
        packages = with pkgs; [
          glfw
          libGL
          libxkbcommon
          pkg-config
          libxcb
          libXft
          libX11
          libX11.dev
          libXrandr
          libXrender
          libXinerama
          libXcursor
          libXi
          zigpkgs."0.17.0"
          python3
        ];
        # On macOS use mkShellNoCC: the Nix C toolchain injects its own SDK and
        # xcrun, which hides the system SDK from Zig. On Linux keep mkShell, whose
        # setup hooks put the X11/GL headers (and their deps) on the include path.
        mkShell = if pkgs.stdenv.isDarwin then pkgs.mkShellNoCC else pkgs.mkShell;
      in {
        devShell = mkShell {
          buildInputs = packages;
          nativeBuildInputs = with pkgs; [cmake pkg-config ncurses fontconfig freetype];
          shellHook = ''
            export SHELL=/usr/bin/bash
          '';
        };
      }
    );
}
