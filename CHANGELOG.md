# Changelog

## [4.3.0](https://github.com/HoppenR/storm-mode.nvim/compare/v4.2.0...v4.3.0) (2026-12-31)


### Features

* :Storm commands as LSP code actions ([7acd8f5](https://github.com/HoppenR/storm-mode.nvim/commit/7acd8f588319699ed2a44723bf9480b2a377ff2e))
* **health:** report unknown and misspelled settings ([749a85d](https://github.com/HoppenR/storm-mode.nvim/commit/749a85d328165b82888c18e940696c807218d002))
* opened windows respect command modifiers ([3df0a0e](https://github.com/HoppenR/storm-mode.nvim/commit/3df0a0e4194eeec4b80f5b5bef83be70d93272ee))

## [4.2.0](https://github.com/HoppenR/storm-mode.nvim/compare/v4.1.0...v4.2.0) (2026-12-18)


### Features

* a .storm directory as project marker, with the name in .storm/package ([f717544](https://github.com/HoppenR/storm-mode.nvim/commit/f71754454852c10382d36b2da4098f630f02f16c))
* **debug:** :Storm debug tree in a split like :InspectTree ([07bbd95](https://github.com/HoppenR/storm-mode.nvim/commit/07bbd95305eec2d0a92925d9daff882faddc9e26))
* report code running and Storm busy as LSP progress ([cc8a095](https://github.com/HoppenR/storm-mode.nvim/commit/cc8a0956d103bbfd195d47b37cd56726bc0f278e))


### Bug Fixes

* **ci:** check the published rock for files that exist ([04e803d](https://github.com/HoppenR/storm-mode.nvim/commit/04e803dd469be8a779f7b6b861681a59d2aa2882))

## [4.1.0](https://github.com/HoppenR/storm-mode.nvim/compare/v4.0.0...v4.1.0) (2026-12-12)


### Features

* a stormrepl filetype, with omnifunc completion ([121e942](https://github.com/HoppenR/storm-mode.nvim/commit/121e94213b1448a5fc96d1b79ea91a9b43daca66))
* show Storm's documentation for the highlighted completion ([94f0d94](https://github.com/HoppenR/storm-mode.nvim/commit/94f0d940cc6b21f0e717c2265c0a94bececea759))


### Bug Fixes

* complete functions that can be called without arguments without () ([34d11d9](https://github.com/HoppenR/storm-mode.nvim/commit/34d11d9a81bc9641a58319a3525085ae82802c67))
* keep a comment's colors when text in it is deleted ([eefffaf](https://github.com/HoppenR/storm-mode.nvim/commit/eefffafc88aa19732201073460e6f7b55a893a2f))
* keep later requests working when Storm fails one ([8864968](https://github.com/HoppenR/storm-mode.nvim/commit/88649684887593f2a530f2adee908252d338c99b))
* report storm-mode's version to vim.lsp ([2235645](https://github.com/HoppenR/storm-mode.nvim/commit/22356454822ef8032884b9d424c79ab957507e06))
* show the errors after a reload, and of a file Storm couldn't open ([0ef6439](https://github.com/HoppenR/storm-mode.nvim/commit/0ef6439f42a800f49adeceebf75a37917c879981))
* stop asking Storm for requests vim.lsp cancelled ([6a67136](https://github.com/HoppenR/storm-mode.nvim/commit/6a67136d50592d818a0b1f972c6586cc79f8e4e7))

## [4.0.0](https://github.com/HoppenR/storm-mode.nvim/compare/v3.2.0...v4.0.0) (2026-12-10)


### ⚠ BREAKING CHANGES

* start Storm with vim.lsp.enable('storm') or :lsp enable storm. :Storm start, close, quit, restart, global and errors, the <Plug> mappings, the StormStarted/StormStopped events, status(), and the highlights, diagnostics, indent_width and autocomplete_min_chars options are gone. .bs files get the filetype basicstorm. Keymaps go in an LspAttach autocommand (:help storm-mode.mappings). Configuration has been removed from a `setup()` call, in favor of `vim.lsp.config`.

### Features

* run Storm as a vim.lsp language server ([4c872fe](https://github.com/HoppenR/storm-mode.nvim/commit/4c872fed75d8f50821816a6820004de4d832654f))


### Bug Fixes

* **names:** look up reference parameters without their & ([368b227](https://github.com/HoppenR/storm-mode.nvim/commit/368b22719267934c6af8f355522adce846038618))

## [3.2.0](https://github.com/HoppenR/storm-mode.nvim/compare/v3.1.0...v3.2.0) (2026-12-05)


### Features

* &lt;Plug&gt; mappings for close, quit and global toggle ([2b31fe1](https://github.com/HoppenR/storm-mode.nvim/commit/2b31fe1f69c423196ba8a2190ed5f59153a9bdaf))


### Bug Fixes

* **complete:** leave out Storm's anonymous names (@ 0), which can't be typed ([cb6b973](https://github.com/HoppenR/storm-mode.nvim/commit/cb6b9732ba6cd54e920be2f5df58cd3884e9a21d))
* show Storm's output a whole line at a time ([1db6e68](https://github.com/HoppenR/storm-mode.nvim/commit/1db6e68cb3c95c87b0b547d986446fa0a5f0c6a9))

## [3.1.0](https://github.com/HoppenR/storm-mode.nvim/compare/v3.0.0...v3.1.0) (2026-12-01)


### Features

* 'commentstring' and 'comments' in storm-mode buffers ([8d184d9](https://github.com/HoppenR/storm-mode.nvim/commit/8d184d98e634cc97f7bbf08a466ad012b973ea90))


### Bug Fixes

* ask Storm which extensions it supports every time, keep storm-mode on :checktime ([dcb1557](https://github.com/HoppenR/storm-mode.nvim/commit/dcb1557ed983bc4f04e72b4fe7fa2aa5e930f537))
* **commands:** quit, restart, repl and debug need a running Storm ([25cfd0c](https://github.com/HoppenR/storm-mode.nvim/commit/25cfd0cecebf2cd2906f31e7972df6ac4afc5f1b))
* requirement versions Storm 0.7.0, and Lua 5.1 ([f76bb7e](https://github.com/HoppenR/storm-mode.nvim/commit/f76bb7eb90be1b0fa03a59049bd6eaea699d8348))

## [3.0.0](https://github.com/HoppenR/storm-mode.nvim/compare/v2.0.0...v3.0.0) (2026-11-28)


### ⚠ BREAKING CHANGES

* storm-mode.nvim requires Neovim 0.12 or newer.

### Features

* **complete:** show the last part of names in the menu ([454924c](https://github.com/HoppenR/storm-mode.nvim/commit/454924c147d661fe9ddf5546cfd45cec725dce9d))
* define :Storm and the mappings without setup() ([28da63a](https://github.com/HoppenR/storm-mode.nvim/commit/28da63ad804e90d8ee7498e903dd3a74b16c0bff))
* go to definition, signature help, REPL buffer and better completion ([48f451f](https://github.com/HoppenR/storm-mode.nvim/commit/48f451fe8beee38b034a0e31ef5ce3f20cb6a223))
* **health:** report 'autocomplete', find the plugin without setup() ([933f46d](https://github.com/HoppenR/storm-mode.nvim/commit/933f46d94384849fa55a15152ccf3aecdaaf00cc))
* **nix:** Storm package in nix/storm.nix, plugin defaults to it ([9e97232](https://github.com/HoppenR/storm-mode.nvim/commit/9e9723231e7daa85957fe59dbd9f1c483628127f))
* require Neovim 0.12 ([3a30b96](https://github.com/HoppenR/storm-mode.nvim/commit/3a30b96f6899386fb9a44a007d0b5ce4449e57a8))


### Bug Fixes

* :Storm errors ignores diagnostics of deleted buffers ([0782d40](https://github.com/HoppenR/storm-mode.nvim/commit/0782d40104a261abf2a0d5f5b5ff290937b293c0))
* setup() changes only the given options ([5d56a5f](https://github.com/HoppenR/storm-mode.nvim/commit/5d56a5fec67ab9c178b8fc71cc29359e8cc07190))
* tell Storm the cursor position like the Emacs plugin ([b1f312e](https://github.com/HoppenR/storm-mode.nvim/commit/b1f312e3e131a52a09a7f4a323f0f324c18c553c))
* **test:** open or close the quickfix window together with the list ([837c752](https://github.com/HoppenR/storm-mode.nvim/commit/837c752754b348c8c58be0320c79312a0575cfd6))

## [2.0.0](https://github.com/HoppenR/storm-mode.nvim/compare/v1.2.1...v2.0.0) (2026-11-23)


### ⚠ BREAKING CHANGES

* requires Neovim 0.11 and Storm 0.8.2. Output goes to messages, notifications and diagnostics. The log `:Storm debug show` is gone.

### Features

* storm-mode 2.0 ([6a3beaa](https://github.com/HoppenR/storm-mode.nvim/commit/6a3beaa4bbf557504fdb8547ae6f1385b884b021))

## [1.2.1](https://github.com/HoppenR/storm-mode.nvim/compare/v1.2.0...v1.2.1) (2026-01-17)


### Bug Fixes

* buffer testing ([76ecd58](https://github.com/HoppenR/storm-mode.nvim/commit/76ecd5819a7a5bc80212ea4ccd5100e4f9615725))


### Miscellaneous Chores

* fix versioning after signing commits ([22f8d41](https://github.com/HoppenR/storm-mode.nvim/commit/22f8d41032ce6a9a64eb40c4778c75ae10325cab))
