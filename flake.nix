{
  description = "zwaylocky — ly-inspired Wayland screen locker in Zig";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs = { self, nixpkgs }:
    let
      systems = [ "x86_64-linux" "aarch64-linux" ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
    in
    {
      # Keep in sync with build.zig.zon (nixpkgs has no ZON parser).
      version = "0.1.1";

      packages = forAllSystems (pkgs: rec {
        zwaylocky = pkgs.zigStdenv.mkDerivation {
          pname = "zwaylocky";
          inherit (self) version;
          src = self;

          nativeBuildInputs = [ pkgs.zig.hook pkgs.pkg-config ];
          buildInputs = [ pkgs.pango pkgs.cairo pkgs.glib pkgs.libxkbcommon pkgs.pam ];
          zigBuildFlags = [ "-Doptimize=ReleaseSafe" ];
          zigCheckFlags = [ "-Doptimize=ReleaseSafe" ];

          meta = {
            description = "ly-inspired Wayland screen locker";
            license = pkgs.lib.licenses.mit;
            platforms = pkgs.lib.platforms.linux;
            mainProgram = "zwaylocky";
          };
        };
        default = zwaylocky;
      });

      devShells = forAllSystems (pkgs: {
        default = pkgs.mkShell {
          packages = [
            pkgs.zig
            pkgs.pkg-config
            pkgs.pango
            pkgs.cairo
            pkgs.glib
            pkgs.libxkbcommon
            pkgs.pam
            pkgs.wayland-protocols
          ];
        };
      });

      # NixOS module: `imports = [ inputs.zwaylocky.nixosModules.default ];`
      # then `programs.zwaylocky.enable = true;` installs the package and defines
      # the `zwaylocky` PAM service (standard pam_unix rules, like programs.sway's
      # pam.swaylock).
      nixosModules.default = { config, lib, pkgs, ... }:
        let
          cfg = config.programs.zwaylocky;
        in
        {
          options.programs.zwaylocky = {
            enable = lib.mkEnableOption "zwaylocky, a ly-inspired Wayland screen locker";
            package = lib.mkOption {
              type = lib.types.package;
              default = self.packages.${pkgs.stdenv.hostPlatform.system}.default;
              description = "Package to use.";
            };
          };
          config = lib.mkIf cfg.enable {
            environment.systemPackages = [ cfg.package ];
            security.pam.services.zwaylocky = { };
          };
        };
    };
}
