# Minecraft Launcher for Nix

Run the official Minecraft Launcher on `x86_64-linux` with Nix flakes enabled.
The default package is `minecraft-launcher`.

The binaries are built with Github Actions and are provided from Cachix. Updates are done on a weekly basis.

## Run with Cachix - Pre-Built Binaries

```sh
cachix use adithyagenie-mc
nix run github:adithyagenie/minecraft-launcher-nix
```

### For flakes

Merge this example into your `flake.nix`, replacing `my-machine` with your host name.

```nix
{
  inputs.minecraft.url = "github:adithyagenie/minecraft-launcher-nix";

  outputs = { nixpkgs, minecraft, ... }: {
    nixosConfigurations.my-machine = nixpkgs.lib.nixosSystem {
      modules = [
        ({ pkgs, ... }: {
          environment.systemPackages = [
            minecraft.packages.${pkgs.stdenv.hostPlatform.system}.minecraft-launcher
          ];

          # Optional Cachix settings
          nix.settings = {
            extra-substituters = [ "https://adithyagenie-mc.cachix.org" ];
            extra-trusted-public-keys = [
              "adithyagenie-mc.cachix.org-1:zl1aHU7gW1rvoKeW3Fvy/H14QWSJQ/DC6oF5eRP0WBc="
            ];
          };
        })
      ];
    };
  };
}
```

> [!WARNING]
> The launcher requires `~/.minecraft` for its files and profiles, even if you
> choose a custom game directory. The wrapper replaces matching files in `~/.minecraft/launcher`
> with symlinks and sets a Nix Java runtime for profiles without a custom Java path.

### LLM-Generated Code

Much of the code here is written by LLM. While I do have a high-level understanding of what's written, I'm not familiar with the nitpicks in it.

If any issue is present, please create an issue.

<details>
<summary>How it works and how to update</summary>

### How it works

[`package.nix`](package.nix) downloads Mojang’s bootstrap and launcher core,
verifies their hashes, and patches the dynamic linker, library paths, and
`xdg-open` call for NixOS.

The wrapper links the patched core into `~/.minecraft/launcher` so the
launcher’s browser subprocesses can find it. It disables the launcher’s
self-updater so Nix manages the installed version.

### Updates

From the repository root, run the updater with network access.

```sh
./update.sh
```

[`update.sh`](update.sh) checks Mojang’s metadata and updates the version,
URLs, and hashes in `package.nix`. If the update fails, it restores the
original file.

To update the pinned nixpkgs input separately, run `nix flake update`.

</details>
