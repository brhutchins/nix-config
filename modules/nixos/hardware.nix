# Hardware concern: Bluetooth and Intel graphics/VAAPI (used by Frigate and
# Jellyfin for hardware tone-mapping and subtitle burn-in).
{ pkgs, ... }: {
  hardware.bluetooth.enable = true;

  hardware.graphics = {
    enable = true;
    extraPackages = with pkgs; [
      intel-media-driver
      # Formerly `vaapiIntel` (renamed in 26.05); hybrid codec keeps the older
      # i965-style paths available.
      (intel-vaapi-driver.override { enableHybridCodec = true; })
      libva-vdpau-driver
      libvdpau-va-gl
      intel-compute-runtime # OpenCL filter support (hardware tonemapping and subtitle burn-in)
    ];
  };
}
