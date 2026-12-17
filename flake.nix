{
  description = "Development environment for zinc_oxide (Rust CLI tool)";

  inputs = {
    fenix = {
      url = "github:nix-community/fenix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    flake-parts.url = "github:hercules-ci/flake-parts";
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    wrangler-flake.url = "github:ryand56/wrangler";
  };

  outputs =
    inputs@{ flake-parts, ... }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      systems = [
        "x86_64-linux"
      ];

      perSystem =
        {
          config,
          pkgs,
          system,
          inputs',
          ...
        }:
        let
          wrangler = inputs'.wrangler-flake.packages.wrangler;
          rust = inputs'.fenix.packages.fromToolchainFile {
            file = ./rust-toolchain.toml;
            sha256 = "sha256-W3A3rtdDaQW5yOvFr5JVTfngRUCKKUqPCPIW/3aH0nM=";
          };
          rustPlatform = pkgs.makeRustPlatform {
            cargo = rust;
            rustc = rust;
          };
        in
        {
          _module.args.pkgs = import inputs.nixpkgs {
            inherit system;
            config.allowUnfree = true;
          };

          packages.default =
            let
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
              buildFeatures = builtins.attrNames (removeAttrs (cargoToml.features or { }) [ "default" ]);
              # nixpkgs' cargo setup hook exports LIBGIT2_NO_VENDOR=1, which makes
              # libgit2-sys ignore the vendored-libgit2 feature and look for a
              # system libgit2 through pkg-config.
              nativeBuildInputs = [
                pkgs.makeWrapper
                pkgs.pkg-config
              ];
              buildInputs = [ pkgs.libgit2 ];
              # The flake tests call `nix` against real flakes, which the build
              # sandbox can't do; run only the git report tests.
              cargoTestFlags = [
                "--test"
                "cli"
              ];
              # `-F` shells out to `nix`. Prefer the user's own (it talks to their
              # daemon), but fall back to a bundled one so the checker always works.
              postInstall = ''
                wrapProgram $out/bin/zinc_oxide --suffix PATH : ${pkgs.lib.makeBinPath [ pkgs.nix ]}
              '';
              meta = {
                inherit (cargoToml.package) description homepage;
                license = pkgs.lib.licenses.mit;
                mainProgram = "zinc_oxide";
              };
            };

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
              claude-code
              cocogitto
              dprint
              just
              keep-sorted
              lazydocker
              lefthook
              ni
              nix-ld
              nodejs_24
              opencode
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
