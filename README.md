<div align="center">

[![Header](./assets/storm-mode-header.png)](https://github.com/HoppenR/storm-mode.nvim)

[![Neovim](https://img.shields.io/badge/Neovim-0.12+-cornflowerblue?style=for-the-badge)](https://neovim.io)
[![LuaRocks](https://img.shields.io/luarocks/v/HoppenR/storm-mode.nvim?color=darkgreen&style=for-the-badge)](https://luarocks.org/modules/HoppenR/storm-mode.nvim)
[![License](https://img.shields.io/badge/license-BSD--2--Clause-black?style=for-the-badge)](./LICENSE)

</div>

## - Introduction - :cloud_with_lightning:

**`storm-mode.nvim`** connects Neovim's LSP client to the language server
built into the [Storm](https://storm-lang.org/) compiler, for Basic Storm
(`.bs`) and Storm's grammars (`.bnf`):

- colors, indentation and errors as diagnostics
- completion with documentation
- hover documentation (`K`), and `:Storm doc` with links to follow
- go to definition (`<C-]>`) and signature help (`<C-s>`), with Neovim's
  LSP keys
- evaluating, running and reloading code in Storm, also as code actions
  (`gra`), and a REPL
- automatic project detection

## - Requirements - :memo:

- [**`Neovim`**](https://neovim.io/) 0.12 or newer.
- [**`Storm`**](https://storm-lang.org/Downloads/index.html) 0.7.0 or newer
  (0.7.9+ recommended).
- For testing: [**`Lux`**](https://lux.lumen-labs.org/) or Nix.

## - Installation - :package:

Install it with one of these, then enable it with `vim.lsp.enable('storm')`
(see Usage below).

<details open>
<summary>vim.pack</summary>

```lua
vim.pack.add({ 'https://github.com/HoppenR/storm-mode.nvim' })
```

To stay on a major version: `{ src = ..., version = vim.version.range('4') }`.

</details>

<details>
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
return { 'HoppenR/storm-mode.nvim', lazy = false }
```

</details>

<details>
<summary>Nix (Home Manager)</summary>

The flake's package defaults to the Storm it builds, so the `compiler` and
`root` settings aren't needed:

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
vim.opt.runtimepath:prepend(vim.fn.expand('~/storm-mode.nvim'))
```

</details>

## - Usage - :books:

```lua
vim.lsp.enable('storm')
-- Only if Storm isn't in /usr/bin/storm and /usr/lib/storm/:
vim.lsp.config('storm', {
    settings = {
        storm = {
            compiler = vim.fn.expand('~/storm/storm'),
            root = vim.fn.expand('~/storm/root/'),
        },
    },
})
```

Storm then starts for `.bs` and `.bnf` files. A git repository, or a
directory with a `.storm/` directory, is a project: a Storm package of its own.

Keymaps and automatic completion go in an `LspAttach` autocommand:

```lua
vim.api.nvim_create_autocmd('LspAttach', {
    callback = function(ev)
        local client = vim.lsp.get_client_by_id(ev.data.client_id)
        if not client or client.name ~= 'storm' then return end
        vim.lsp.completion.enable(true, client.id, ev.buf, { autotrigger = true })
        vim.keymap.set('n', '<localleader>r', '<Cmd>Storm run cursor<CR>',
            { buffer = ev.buf, desc = 'Storm: run cursor' })
    end,
})
```

See `:help storm-mode` for the commands and settings, and
`:help storm-mode.troubleshooting` if something doesn't work.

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
