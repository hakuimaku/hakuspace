# NixOS Integration

> [!WARNING]
> This is a legacy guide. Development and testing focus on **Arch Linux**; NixOS installation is unsupported.
> `nix/hakuspace-config.nix` predates Hikai/Quickshell (it omits `quickshell`, `qt6-multimedia*`, `wl-mirror`, `qt5ct`/`qt6ct`, `blueman`, and `ly`, and `nix/flake.nix` pins `nixpkgs` to `nixos-26.05`).

The sections below document the retained legacy implementation. The current `install.sh` stops at the Arch-only `scripts/dependencies.sh` gate on NixOS before reaching Step 4.1 (`scripts/nixos.sh install`) or Step 7 (`scripts/nixos.sh rebuild`), so these flows should not be treated as currently supported installer behavior.

The NixOS configuration templates and flake live in the `nix/` directory at the root of the repo (`nix/flake.nix`, `nix/flake.nix.example`, `nix/hakuspace-config.nix`). There is no root `flake.nix`.

## 1. Offline Mode (Local Config)
If your system uses a traditional `/etc/nixos/configuration.nix` setup without Flakes:
- The retained `scripts/nixos.sh` install flow was designed to prompt for Offline Mode.
- It copies `nix/hakuspace-config.nix` into `/etc/nixos/hakuspace-config.nix`.
- It then attempts to automatically inject `./hakuspace-config.nix` into the `imports = [ ... ];` block of your `/etc/nixos/configuration.nix` using `sed`.
- You can manually run `sudo nixos-rebuild switch` to apply the changes.
- During `update.sh` (Block 4), if `nixos-rebuild` is present, it skips `./scripts/packages.sh` and runs `scripts/nixos.sh update` to ask whether to overwrite `hakuspace-config.nix` with the latest version from the repo and rebuild.

## 2. Online Mode (Flakes)
If your system uses a Flake-based setup (`/etc/nixos/flake.nix`):
- The retained `scripts/nixos.sh` install flow was designed to prompt for Online Remote Mode.
- It copies `nix/flake.nix.example` to `/etc/nixos/flake.nix` (Warning: This will overwrite an existing `flake.nix`, so it prompts you first).
- This template consumes the flake at `nix/flake.nix` via `github:hakuimaku/hakuspace?dir=nix`, pulling NixOS modules directly from this GitHub repository.
- During `update.sh`, if it detects the `hakuspace.nixosModules.default` pattern in your `flake.nix`, it was designed to prompt to run `sudo nix flake update` and rebuild the system automatically.

## Notes
- In `install.sh`, the NixOS hooks sit in Step 4.1 (`scripts/nixos.sh install`) and Step 7 (`scripts/nixos.sh rebuild`), neither of which is reached on stock NixOS systems because `scripts/dependencies.sh` exits first.
- In `update.sh`, package installation via `packages.sh` is skipped when `nixos-rebuild` is found, while `doctor.sh` still audits shared Quickshell/QtMultimedia runtime dependencies (`scripts/packages.sh --audit-runtime`).
