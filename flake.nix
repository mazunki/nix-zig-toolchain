{
  description = "zig toolchain (zig + zls)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-25.05";
    zig-overlay.url = "github:mitchellh/zig-overlay";
    zls.url = "github:zigtools/zls/0.17.x";
  };

  outputs = { self, nixpkgs, zig-overlay, zls }:
  let
    version = "0.17.1";

    systems = builtins.attrNames zig-overlay.packages;
    forAllSystems = f: builtins.listToAttrs (map (system: {
      name = system;
      value = f system;
    }) systems);

    pkgsFor = system: import nixpkgs { inherit system; };

    # $HOME is fake/unwritable in nix build sandboxes, and zig defaults its
    # global cache dir under $HOME
    zigFor = system:
      let
        pkgs = pkgsFor system;
        zigReal = zig-overlay.packages.${system}.${version};
      in
      pkgs.symlinkJoin {
        name = "zig-${version}";
        paths = [ zigReal ];
        nativeBuildInputs = [ pkgs.makeWrapper ];
        postBuild = ''
          wrapProgram $out/bin/zig --run '
            : "''${ZIG_GLOBAL_CACHE_DIR:=''${TMPDIR:-/tmp}/zig-cache}"
            export ZIG_GLOBAL_CACHE_DIR
          '
        '';
      };

    zlsFor = system: zls.packages.${system}.default;

    mkZigPackage = { pkgs, zig, pname, src, zigArgs ? "", deps ? { }, meta ? { } }:
      let
        zon = builtins.readFile (src + "/build.zig.zon");
        hashOf = name: builtins.head (builtins.match ''.*\.${name} = \.\{[^}]*\.hash = "([^"]+)".*'' zon);
        place = name: dep: "cp -r ${dep} zig-pkg/${hashOf name}";
      in
      pkgs.stdenv.mkDerivation {
        name = pname;
        nativeBuildInputs = [ zig ];
        inherit src meta;
        postPatch = pkgs.lib.optionalString (deps != { }) ''
          mkdir -p zig-pkg
          ${pkgs.lib.concatStringsSep "\n" (pkgs.lib.mapAttrsToList place deps)}
        '';
        buildPhase = ''
          zig build --release=fast ${zigArgs}
        '';
        installPhase = ''
          zig build --prefix "$out" --release=fast ${zigArgs}
        '';
      };

    # zig-out/bin goes first on PATH, found by walking up to flake.nix from
    # wherever the shell starts; `shellHook` runs after that
    mkZigShell = { pkgs, extraPackages ? [], shellHook ? "" }:
      pkgs.mkShell {
        packages = [ (zigFor pkgs.system) (zlsFor pkgs.system) ] ++ extraPackages;
        shellHook = ''
          root=$PWD
          while [ "$root" != / ] && [ ! -e "$root/flake.nix" ]; do root=''${root%/*}; root=''${root:-/}; done
          [ -e "$root/flake.nix" ] && export PATH="$root/zig-out/bin:$PATH"
          unset root
        '' + shellHook;
      };
  in
  {
    inherit forAllSystems;

    packages = forAllSystems (system: {
      zig = zigFor system;
      zls = zlsFor system;
    });

    lib = {
      inherit pkgsFor mkZigPackage mkZigShell;
    };

    devShells = forAllSystems (system: {
      default = (pkgsFor system).mkShell {
        packages = [ (zigFor system) (zlsFor system) ];
      };
    });

    templates.default = {
      path = ./templates/default;
      description = "zig ${version} project scaffold using this toolchain's devShell";
    };
  };
}
