{ lib, rustPlatform, sqlite, src }:

# Standalone Rust TUI for annotating Markdown in the terminal
# (https://github.com/plannotator/plannotator-tui). Not in nixpkgs and upstream
# ships no flake, so we build the pinned source here. The whole dependency
# graph is crates.io-only (no git deps), so `cargoLock.lockFile` resolves and
# pins everything from the workspace lockfile without a separate cargo hash.
#
# The binary crate's dev-dependencies pull `rusqlite`/`libsqlite3-sys` with the
# `bundled` feature; `doCheck = false` avoids compiling a C SQLite just to run
# tests. nixpkgs 26.11's rustc (1.99) satisfies the workspace `rust-version = "1.96"`.
rustPlatform.buildRustPackage {
  pname = "plannotator-tui";
  version = "0.9.4";

  inherit src;

  cargoLock.lockFile = "${src}/Cargo.lock";

  doCheck = false;

  # nixpkgs 26.11's macOS SDK does not expose libsqlite3 to the linker, and
  # some release-path crates link `-lsqlite3`; point it at nixpkgs' sqlite.
  buildInputs = [ sqlite ];

  meta = {
    description = "Annotate Markdown in the terminal - standalone, and as a Herdr plugin";
    homepage = "https://github.com/plannotator/plannotator-tui";
    license = lib.licenses.mit;
    mainProgram = "plannotator-tui";
  };
}
