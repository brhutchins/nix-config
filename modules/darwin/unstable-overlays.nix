# Overlays applied to the nixpkgs-unstable instance that `unfree-personal.nix`
# and `unfree-work.nix` import as `pkgs.unstable`. They affect only that
# instance, so the pinned stable nixpkgs is untouched.
[
  (final: prev: {
    # nixpkgs pins ketch 0.14.0; track the current release instead. 0.14.0's
    # default search backend is `brave` and needs a key, whereas 0.16+ has the
    # keyless `auto` fallback chain and newer providers/backends, so this is a
    # real upgrade rather than cosmetic.
    #
    # TestRegistryConfigCompatibilityGolden snapshots a dev build's user_agent
    # ("ketch/dev"), but Nix stamps the release version via the package's own
    # ldflags, which buildGoModule also passes to `go test`, so that one golden
    # differs (only in user_agent). The versionCheckHook install check still
    # verifies `ketch version`, so the release stamp is still exercised.
    ketch = prev.ketch.overrideAttrs (old: {
      version = "0.18.1";
      src = prev.fetchFromGitHub {
        owner = "1broseidon";
        repo = "ketch";
        tag = "v0.18.1";
        hash = "sha256-vXSYQJBZ0Eypy3S0qvJUEEk9SZnnIWmQ5DU3TGyuwfk=";
      };
      vendorHash = "sha256-NqZlxCbXfH4OJQGEVQwA6uu5LLlKDmwGYDRM6V8U/+4=";
      checkFlags = (old.checkFlags or [ ]) ++ [ "-skip" "TestRegistryConfigCompatibilityGolden" ];
    });

    # The 18.22+ e2e suites spawn interactive bash from the fresh test HOME,
    # but nix-darwin's generated /etc/bashrc sources set-environment, which
    # reassigns PATH wholesale and drops that HOME's bin dir. Every bash test
    # then runs `atuin init bash` and dies with "command not found" (the plain
    # bash-preexec variants, plus `e2e_capture`), so the pty never gets atuin's
    # keybindings/OSC markers and the tests time out; NixOS/nixpkgs#573527 is
    # this Darwin-only failure. Setting NOSYSBASHRC in the test env makes
    # /etc/bashrc return before it clobbers PATH. Done in postPatch with a
    # file guard so it is a no-op on the pre-18.22 releases that have no e2e
    # tests (e.g. the 18.21.0 in the current lock).
    #
    # Both reasons to patch atuin are about *building it from source on this
    # host*: a Darwin-only test environment (above) and a live pi session on
    # the build host (below). Patching changes the derivation's hash, and a
    # patched derivation is never substitutable — so every host that imports
    # this overlay, `hl` included, has to compile atuin's ~780-crate workspace
    # and its release-mode test build locally. On `hl` (no swap, Frigate,
    # Jellyfin and Home Assistant resident) that compile is what the kernel
    # OOM-killed. Gate the patch on Darwin so Linux hosts keep nixpkgs'
    # unmodified derivation, which Hydra builds and cache.nixos.org serves.
    atuin =
      if final.stdenv.hostPlatform.isDarwin then
        prev.atuin.overrideAttrs (old: {
          postPatch = (old.postPatch or "") + ''
            if [ -f crates/atuin/tests/common/mod.rs ]; then
              substituteInPlace crates/atuin/tests/common/mod.rs \
                --replace-warn \
                  '("ATUIN_DAEMON__SOCKET_PATH".into(), self.socket().display().to_string()),' \
                  '("ATUIN_DAEMON__SOCKET_PATH".into(), self.socket().display().to_string()),
                ("NOSYSBASHRC".into(), "1".into()),'
            fi
          '';
          # 18.24.2's e2e_ai_sessions suite is not hermetic for pi: pi records no
          # live session, so atuin treats *any* pi process on the machine as a
          # possible writer of a session whose transcript changed in the last two
          # minutes (harnesstools/sync/liveness.rs: `RECENT` + `agent_running`).
          # The e2e transcripts are written moments before the test resumes them,
          # so with a pi session open on the build host (e.g. a darwin-rebuild
          # started from pi) `atuin threads resume` refuses with "Pi is running
          # this session here" and three tests fail:
          #
          #   a_copy_behind_another_machine_catches_up_as_it_resumes
          #   a_diverged_copy_resumes_only_as_chosen
          #   a_session_gone_on_with_elsewhere_catches_up_where_it_came_from
          #
          # (all three only for their `Agent::Pi` case). libtest's --skip is a
          # plain substring, so it cannot name a test *and* its agent: skipping the
          # pi parameterisation also drops pi's capture/restore/fork cases, which
          # do pass. Those catch-up/switch flows still run for Claude, Codex and
          # opencode.
          checkFlags = (old.checkFlags or [ ]) ++ [ "--skip=Agent__Pi" ];
        })
      else
        prev.atuin;

    # nixpkgs ships curl-impersonate 2.1.1, which lacks the chrome136/chrome142
    # profiles. `curl_cffi` 0.16.0 (used by pkgs.unstable.searxng) resolves its
    # bare "chrome" alias to chrome136, so nixpkgs' curl-cffi disables its
    # impersonation tests with "Impersonating chrome136 is not supported".
    # Upstream 2.2.2 adds chrome136/142/145/146/150 and its vendored deps
    # (curl, brotli, BoringSSL, nghttp2, ngtcp2, nghttp3, zlib, zstd, libidn2)
    # are identical to 2.1.1's deps.nix, so only `version` and `src` need to
    # change (overrideAttrs does not re-evaluate `src` from a new `version`).
    # The Darwin linker patch and the build-libidn2.sh substitution still apply
    # unchanged to v2.2.2 (verified against the tag commit).
    curl-impersonate = prev.curl-impersonate.overrideAttrs (old: {
      version = "2.2.2";
      src = prev.fetchFromGitHub {
        owner = "lexiforest";
        repo = "curl-impersonate";
        rev = "107d67f9f7a518334b1b11e4810637e70b2671a7"; # v2.2.2
        hash = "sha256-BrMhM18L/tLjGMKu6JUPOzeuUQzuSCZzcCyJPHJWp20=";
      };
    });
  })
]
