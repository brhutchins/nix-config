{ username, ... }: {
  nixpkgs.hostPlatform = "aarch64-darwin";

  system.primaryUser = "${username}";

  users.users.${username}.home = "/Users/${username}";

  environment.variables.EDITOR = "nvim";

  system.defaults = {
    dock = {
      appswitcher-all-displays = true;
      autohide = true;
      mru-spaces = false;
      expose-group-apps = true;
    };
    finder = {
      AppleShowAllExtensions = true;
      CreateDesktop = false;
      FXDefaultSearchScope = "SCcf";
      FXPreferredViewStyle = "clmv";
      ShowPathbar = true;
    };
  };

  services.tailscale.enable = true;

  # No `security.pki.caCertificateBlacklist` needed: nix-darwin's
  # modules/security/pki already blacklists "Comodo AAA Services root"
  # (CVE-2026-111943) and only blacklists the compromised eMudhra roots
  # (emSign ECC Root CA - G3 etc.) when pkgs.cacert.version < 3.131.1.
  # NSS 3.131.1 dropped those certs, and buildcatrust hard-fails on
  # blacklist entries missing from certdata (NixOS/nixpkgs#249080), which
  # is exactly what broke the 26.11 bump.
}
