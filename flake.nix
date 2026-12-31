{
  description = "Development environment for zinc_oxide (Rust CLI tool)";

  # In the yggdrasil monorepo this is a subflake of the root flake, which makes
  # its shared inputs (nixpkgs, fenix, flake-parts) follow the root's, so the
  # toolchain is the monorepo's one stable Rust (rust/toolchain.nix `build`).
  # Standalone (the public GitHub repo), flake.lock pins the same revs.
  inputs = {
    fenix = {
      url = "github:nix-community/fenix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    wrangler-flake.url = "github:ryand56/wrangler";
  };

  outputs = inputs @ {flake-parts, ...}:
    flake-parts.lib.mkFlake {inherit inputs;} {
      systems = [
        "x86_64-linux"
      ];

      perSystem = {
        config,
        pkgs,
        system,
        inputs',
        ...
      }: let
        wrangler = inputs'.wrangler-flake.packages.wrangler;
        # ./rust-toolchain.toml is a byte-identical copy of the yggdrasil root's;
        # its channel is resolved with the same manifest sha256 as the monorepo's
        # rust/toolchain.nix (the root's `rust-toolchain-sync` asserts the store
        # paths agree). Keep the component list equal to `build` there.
        manifest = inputs'.fenix.packages.fromToolchainName {
          name = (builtins.fromTOML (builtins.readFile ./rust-toolchain.toml)).toolchain.channel;
          sha256 = "sha256-t1CsQqHaN+T3yycrJ5JtzP14MqXFAuxXBqS7nG4fRB8=";
        };
        rust = manifest.withComponents [
          "cargo"
          "clippy"
          "rust-src"
          "rustc"
          "rustfmt"
        ];
        rustPlatform = pkgs.makeRustPlatform {
          cargo = rust;
          rustc = rust;
        };
      in {
        _module.args.pkgs = import inputs.nixpkgs {
          inherit system;
          config.allowUnfree = true;
        };

        packages.default = let
          cargoToml = builtins.fromTOML (builtins.readFile ./Cargo.toml);
        in
          rustPlatform.buildRustPackage {
            pname = cargoToml.package.name;
            inherit (cargoToml.package) version;
            src = pkgs.lib.fileset.toSource {
              root = ./.;
              fileset = pkgs.lib.fileset.unions [
                ./Cargo.lock
                ./Cargo.toml
                ./src
                ./tests
              ];
            };
            cargoLock.lockFile = ./Cargo.lock;
            # Ship every Cargo feature, so new features reach flake users
            # without touching this file.
            buildFeatures = builtins.attrNames (removeAttrs (cargoToml.features or {}) ["default"]);
            nativeBuildInputs = [pkgs.makeWrapper];
            # nixpkgs' cargo setup hook would export LIBGIT2_NO_VENDOR=1 to link
            # the system libgit2, but nixpkgs' (1.9.x) is too old for
            # libgit2-sys 0.19 (needs 2.0). Opt out of the hook and build the
            # vendored libgit2 the crate ships, like every non-Nix build does.
            dontCargoUseSystemLibs = true;
            # The flake tests call `nix` against real flakes, which the build
            # sandbox can't do; run only the git report tests.
            cargoTestFlags = [
              "--test"
              "cli"
            ];
            # `-F` shells out to `nix`. Prefer the user's own (it talks to their
            # daemon), but fall back to a bundled one so the checker always works.
            postInstall = ''
              wrapProgram $out/bin/zinc_oxide --suffix PATH : ${pkgs.lib.makeBinPath [pkgs.nix]}
            '';
            meta = {
              inherit (cargoToml.package) description homepage;
              license = pkgs.lib.licenses.mit;
              mainProgram = "zinc_oxide";
            };
          };

        packages.toolchain = rust;

        checks.package = config.packages.default;

        # to use other shells, run:
        # nix develop . --command fish
        devShells.default = pkgs.mkShell {
          buildInputs = with pkgs; [
            # keep-sorted start
            autoPatchelfHook
            cargo-audit
            cargo-deb
            cargo-deny
            cargo-edit
            cargo-hack
            cargo-workspaces
            cocogitto
            dprint
            just
            keep-sorted
            lazydocker
            lefthook
            manifest.rust-analyzer
            ni
            nix-ld
            nodejs_24
            pnpm
            rust
            watchexec
            # wrangler
            wrangler
            # keep-sorted end
          ];

          # The workerd binary npm installs into website/node_modules is linked
          # for a generic Linux and won't run on NixOS. Point miniflare (used by
          # `wrangler dev` and vitest-pool-workers) at the one the Nix wrangler
          # package ships, which is already patched.
          # miniflare only works with the workerd release it was built for, so
          # keep website's wrangler pinned to the version of ${wrangler}.
          # These versions drift: `nix flake update` bumps the Nix wrangler
          # while website/pnpm-lock.yaml stays put, and `wrangler dev` then
          # misbehaves (e.g. 404 on `/`). After updating, run
          # `pnpm add -D wrangler@<new nix version>` in website/.
          # @cloudflare/vitest-pool-workers bundles its own miniflare and can
          # drift the same way.
          MINIFLARE_WORKERD_PATH = "${wrangler}/lib/node_modules/workerd/bin/workerd";

          # website/package.json pins an older pnpm via `packageManager`; pnpm
          # would switch to a downloaded, generic-Linux build that can't run on
          # NixOS. Use the Nix pnpm instead.
          pnpm_config_manage_package_manager_versions = "false";

          shellHook = ''
            export LD_LIBRARY_PATH=${pkgs.nix-ld}/lib:$LD_LIBRARY_PATH
            export NIX_LD=${pkgs.glibc}/lib/ld-linux-x86-64.so.2
            echo "Development environment is ready!"

            cargo -V

            lefthook install
          '';
        };
      };
    };
}
