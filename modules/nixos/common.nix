# Base system concern: user, packages, nix settings, locale, SSH.
{ pkgs, username, ... }: {
  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

  users.users.${username} = {
    isNormalUser = true;
    extraGroups = [ "wheel" ];
    shell = pkgs.zsh;
    # Do not add `neovim` to `packages` here. With
    # `home-manager.useUserPackages`, Home Manager installs its wrapped nvim
    # into the same per-user profile (/etc/profiles/per-user/<name>). A plain
    # neovim here wins the `bin/nvim` collision, so the managed init.lua runs
    # without the wrapper's plugin packpath (E185: Cannot find colorscheme).
  };

  programs.zsh.enable = true;

  environment.systemPackages = with pkgs; [
    fd
    git
    iptables
    tree
    ripgrep
    neovim
    usbutils
    wget
    wgnord
    magic-wormhole-rs
  ];

  # Some programs need SUID wrappers, can be configured further or are
  # started in user sessions.
  programs.mtr.enable = true;

  services.openssh.enable = true;

  time.timeZone = "Europe/Amsterdam";

  i18n.defaultLocale = "en_US.UTF-8";
  console = {
    font = "Lat2-Terminus16";
    keyMap = "colemak";
  };
}
