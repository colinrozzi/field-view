{
  description = "field-view: a read-only viewer for a field, as one bundled package (README)";

  inputs = {
    # binaryen, which the bundler's wasm-merge composes the package with
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    # the field library the viewer loads (peer.wisp, paths.wisp): the commit vendor/field pins
    # (v0.1.9); CI checks the two agree. A flake's source leaves submodules out, so the build takes
    # the files from here
    field = { url = "github:colinrozzi/field/b7aa4c8e437eda907d647351cfb8aded5c91cbd0"; flake = false; };
  };

  outputs = { self, nixpkgs, field, ... }:
    let
      system = "x86_64-linux";
      pkgs = import nixpkgs { inherit system; };
      # the bundler: theater-repl's linux release binary (statically linked), the version WISP
      # names, by its published sha256 (field-node pins the same); CI checks the same pin
      wisp = pkgs.runCommand "theater-repl-v0.1.88" { } ''
        mkdir -p $out/bin
        cp ${pkgs.fetchurl {
          url = "https://github.com/colinrozzi/wisp/releases/download/v0.1.88/theater-repl-linux-x86_64";
          sha256 = "75ccf2b03651cdf140f00e7f88998fd2ddf19b564e4fd641936c6184644e1612";
        }} $out/bin/theater-repl
        chmod +x $out/bin/theater-repl
      '';
      # field-viewer.wasm, by package.sh, from the viewer's sources and the pinned field library only;
      # with the manifest template it was bundled against and its sha256
      field-viewer = pkgs.runCommand "field-viewer" { nativeBuildInputs = [ pkgs.binaryen ]; } ''
        export HOME=$TMPDIR
        mkdir -p src/package src/vendor/field $out
        cp ${./package.sh} src/package.sh
        cp ${./package-start.wisp} src/package-start.wisp
        cp ${./viewer.wisp} src/viewer.wisp
        cp ${./page.wisp} src/page.wisp
        cp ${./package/field-viewer.toml} src/package/field-viewer.toml
        cp ${field}/peer.wisp ${field}/paths.wisp src/vendor/field/
        THEATER_REPL=${wisp}/bin/theater-repl bash src/package.sh $out
        cp ${./package/field-viewer.toml} $out/field-viewer.toml
        (cd $out && sha256sum field-viewer.wasm > field-viewer.wasm.sha256)
      '';
    in
    {
      packages.${system} = {
        inherit field-viewer wisp;
        default = field-viewer;
      };
      # the tools the tests run with: the pinned bundler and daemon, binaryen, python3
      devShells.${system}.default = pkgs.mkShell {
        packages = [ wisp pkgs.binaryen pkgs.python3 pkgs.iproute2 ];
      };
    };
}
