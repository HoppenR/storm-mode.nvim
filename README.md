<div align="center">

[![Header](./assets/storm-mode-header.png)](https://github.com/HoppenR/storm-mode.nvim)

[![Neovim](https://img.shields.io/badge/Neovim-0.12+-cornflowerblue?style=for-the-badge)](https://neovim.io)
[![LuaRocks](https://img.shields.io/luarocks/v/HoppenR/storm-mode.nvim?color=darkgreen&style=for-the-badge)](https://luarocks.org/modules/HoppenR/storm-mode.nvim)
[![License](https://img.shields.io/badge/license-BSD--2--Clause-black?style=for-the-badge)](./LICENSE)

</div>

## - Introduction - :cloud_with_lightning:

**`storm-mode.nvim`** is a Neovim plugin for the language server built into
the [Storm](https://storm-lang.org/) compiler, for all of Storm's languages.

- Syntax highlighting and indentation.
- Name completion with `<C-n>`, or as you type with `'autocomplete'`; `<C-y>`
  adds the `()` of a function.
- Documentation with `K` or `:Storm doc`, go to definition with `gd`, and
  signature help with `<C-s>` in insert mode.
- Errors as diagnostics, and in the quickfix list with `:Storm errors`.
- Evaluating, running and reloading code in the running Storm, and a REPL
  buffer (`:Storm repl`).
- `<Plug>` mappings for your own keymaps.

## - Requirements - :memo:

- Up to date version of [**`Neovim`**](https://neovim.io/), v0.12.0 or newer!
- [**`Storm`**](https://storm-lang.org/Downloads/index.html) 0.7.0 or newer
  (0.7.9 or newer recommended). Distribution packages may be older: with
  Ubuntu 24.04's 0.6.20, `:Storm eval`, `run`, `reload` and the REPL don't
  work. With Nix, `nix build .#storm-lang` builds a supported version.
- For testing: [**`Lux`**](https://lux.lumen-labs.org/), or Nix (see
  Testing below).

## - Installation - :package:

Use your favorite method of installation.

<details open>
<summary>Rocks.nvim</summary>

Run `:Rocks install storm-mode.nvim`.

</details>

<details>
<summary>Lux</summary>

```bash
lx --preset nvim install storm-mode.nvim
```

```lua
vim.opt.packpath:prepend(vim.fn.expand('~/.local/share/lux/tree/jit/site'))
```

</details>

<details>
<summary>Lazy.nvim</summary>

```lua
return {
    'HoppenR/storm-mode.nvim',
    -- opts = { ... }, -- options, see :help storm-mode.setup()
}
```

</details>

<details>
<summary>Nix (Home Manager)</summary>

The flake's package defaults to the Storm it builds, so no setup is needed:

```nix
# inputs.storm-mode-nvim.url = "github:HoppenR/storm-mode.nvim";
programs.neovim.plugins = [
  storm-mode-nvim.packages.${pkgs.stdenv.hostPlatform.system}.storm-mode-nvim
];
```

Storm is built from source; to download it prebuilt instead, add the cache:

```nix
nix.settings = {
  extra-substituters = [ "https://storm-mode.cachix.org" ];
  extra-trusted-public-keys = [
    "storm-mode.cachix.org-1:GlhdGSxxBzQVaOsJEtXQCGOf3mPocPFe2vZSVql1G3E="
  ];
};
```

</details>

<details>
<summary>Manually (release zip)</summary>

Each [release](https://github.com/HoppenR/storm-mode.nvim/releases) has a
`storm-mode.nvim-vX.Y.Z.zip`. The `storm-mode.nvim` folder in it is the whole
plugin. Either copy the folder to `~/.local/share/nvim/site/pack/storm/start/`,
or keep it anywhere and add to `~/.config/nvim/init.lua`:

```lua
vim.opt.runtimepath:prepend(vim.fn.expand('~/storm/storm-mode.nvim'))
```

</details>

> [!IMPORTANT]
> `storm-mode.nvim` requires Storm to be installed on the system. Calling
> `require('storm-mode').setup()` is optional; it's needed if Storm is
> installed somewhere other than `/usr/bin/storm` and `/usr/lib/storm/`, or
> to change other options.
>
> See [**the documentation**](./doc/storm-mode.txt) for
> more info and examples on how to set up `storm-mode.nvim`.

## - Troubleshooting - :mag:

The `:checkhealth storm-mode` command can help troubleshoot configuration
issues.

If names from your own files don't complete or resolve, or `:Storm run` can't
find your functions, the files aren't in a package Storm knows. Add the
project with the `include` option, for example from a per-project
`.nvim.lua`: see `:help storm-mode.packages`.

## - Usage - :books:

Run `:Storm start` in a buffer, or `:Storm global` to use storm-mode for all
supported files. To always use it, add to your `init.lua`:

```lua
require('storm-mode.commands')
vim.cmd.Storm('global')
```

See `:help storm-mode` for the commands, options and `<Plug>` mappings.

## - Testing - :test_tube:

The tests start Storm, so they need it installed.

With Nix, the dev shell provides Storm, Neovim and the test tools:
```bash
nix develop --command busted
```

Without Nix, use [Lux](https://lux.lumen-labs.org/). It installs the test
tools and runs the tests with the `nvim` on your `PATH`. If Storm isn't in
`/usr/bin/storm` and `/usr/lib/storm/`, say where it is first:
```bash
export STORM_COMPILER=~/storm/storm
export STORM_ROOT=~/storm/root/
lx --no-luarc test  # --no-luarc: don't let Lux rewrite .luarc.json
```

## - License - :balance_scale:

`storm-mode.nvim` is free software and uses the same `BSD-2-Clause` license as
Storm.
