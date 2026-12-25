# `vscode-ext-hook`

A small `mkShell` setup hook[^1] to allow specifying vscode extensions to have
installed if the user has vscode/vscodium.

```nix
let
    pkgs = import <nixpkgs> { };
    vscode-ext-hook = import pins.vscode-ext-hook { inherit pkgs; };
in
pkgs.mkShell {
    packages = with pkgs; [
        clang-tools
        lldb
        nixd

        vscode-ext-hook
    ];

    vscodeExtensions = with pkgs.vscode-extensions; [
        llvm-vs-code-extensions.vscode-clangd
        llvm-vs-code-extensions.lldb-dap
        christian-kohler.path-intellisense
        jnoortheen.nix-ide
    ];
}
```

> [!TIP]
>
> Using non-packaged extensions from the marketplace is just as easy as packaged ones (i.e. from `pkgs.vscode-extensions`), by using `pkgs.vscode-utils.extensionsFromVscodeMarketplace`
>
> <details><summary>Example of using marketplace extensions</summary>
>
> ```nix
> vscodeExtensions =
>   let
>     nixExts = with vscode-extensions; [
>       rust-lang.rust-analyzer
>     ];
>
>     mktplcExts = vscode-utils.extensionsFromVscodeMarketplace [
>       { name = "vscode-glsllint"; publisher = "dtoplak"; version = "1.9.2"; hash = "sha256-HALX26nx3Fudi20n4azuAfLtInIYp+txbs2utVR394w="; }
>     ];
>   in
>    nixExts ++ mktplcExts;
> ```
>
> </details>

## Features

The two important features of this hook are:
- allowing the user to have their globally installed extensions alongside the
  shell-specified ones
- not adding vscode to the shell closure if it's not installed

That is, this hook is basically supposed to be a better implementation of the
seldom-used `.vscode/extensions.json` file. Eventually, I'd even like to
[use that file directly](https://github.com/blokyk/vscode-ext-hook/issues/1).

> [!NOTE]
> This is obviously impure and it's entirely possible there will be conflicts
> between extensions the user installed and ones you specified (e.g. clangd vs
> microsoft c/c++). However, in most cases this is still cleaner than installing
> new extensions globally just for a random project from a stranger.

> [!TIP]
> If you don't care about these features, you should use
> `pkgs.vscode-with-extensions`, which is a lot cleaner and more practical.

Note that any extension you install with the vscode from the shell will be
purely ephemeral, and will be lost once you close that shell. This is useful for
just quickly trying out some extensions, but you will need to manually modify
the `vscodeExtensions` list if you want to add any of them permanently. In fact,
*the best way to try out new extensions is to use the `--install-extension`
command-line option* of the `code`/`codium` binary, which is intercepted by our
wrapper to print the nix code that you'd need to add to your devshell (in
addition to actually installing the extension for the current vscode, of course).
This is mainly useful to avoid figuring out extension versions and hashes :p

```sh
$ code --install-extension hangxingliu.vscode-systemd-support
info: trying to get the extension from nixpkgs...
info: trying to get the extension from the microsoft marketplace...
info: installing the extension for the current vscode...
installed 'hangxingliu.vscode-systemd-support' successfully!
hint: if you want to permanently add this extension to your devshell,
      append the following expression to the `vscodeExtensions` list:
        pkgs.vscode-utils.extensionFromVscodeMarketplace { publisher = "hangxingliu"; name = "vscode-systemd-support"; version = "3.0.0"; hash = "sha256-K1fXE0AxkWdHsQC3uUFcJecJqB5PpJVzVdtfPSw4+eg="; }
```

```sh
$ codium --install-extension timonwong.shellcheck
info: trying to get the extension from nixpkgs...
info: installing the extension for the current vscode...
installed 'timonwong.shellcheck' successfully!
hint: if you want to permanently add this extension to your devshell,
      append the following expression to the `vscodeExtensions` list:
        pkgs.vscode-extensions.timonwong.shellcheck
```

Extensions are fetched in a few different ways: **if a specific version is given**
(with the `publisher.name@version` syntax), extensions are always fetched from
the marketplace (Visual Studio Marketplace for `code`, and Open-VSX for `codium`).
However, **if no version is specified**, the wrapper will first try to check if
the requested extension exists in nixpkgs'[^2] `vscode-extensions` set, and will
fallback to downloading it from the marketplace if it doesn't exist. (Unfree
and broken extensions will simply cause the installer to error-out if the
user doesn't set the right environment variables (e.g. `NIXPKGS_ALLOW_UNFREE=1`),
instead of falling back to the marketplace. If you want to use the marketplace
version of an unfree or broken extension, specify `@latest` as the version.)

[^2]: the nixpkgs instance that will be used will be either `<nixpkgs>`, if it
      exists in `NIX_PATH` when the installer is run, or it will be the
      `pkgs.path` of the nixpkgs instance that was used when importing
      `vscode-ext-hook` (defaulting to a potentially old pinned version if you
      didn't pass any, see [Installation](#installation) for more info).

Several things to note:
- if a version **isn't** specified, this will first try to find the extension in
  nixpkgs' `vscode-extensions`, but if it's not available there, it will fall
  back on fetching it from the marketplace (Visual Studio Marketplace for `code`,
  and Open-VSX for `codium`)
- if a version **is** specified (other than `@latest`), it will always use the
  marketplace
- unlike the upstream `--install-extension` option, this cannot be used to
  install local extensions by feeding it a path
- unlike the upstream option, this will *always* ephemerally update an existing
  extension, with having to specify `--force` -- but this is also only scoped to
  this shell, and won't affect the *globally* installed extensions!

## Installation

To use `vscode-ext-hook`, you can use any pinning method you like to get the
source code:


- <details>
    <summary>
      using <a href="https://github.com/andir/npins">npins</a>
    </summary>

  ```sh
  npins add github blokyk vscode-ext-hook -b main
  ```

  </details>

- <details>
    <summary>
      using <a href="https://nix.dev/tutorials/first-steps/towards-reproducibility-pinning-nixpkgs#pinning-packages-with-urls-inside-a-nix-expression">
        <code>fetchTarball</code>
      </a>
    </summary>

  ```nix
  let
    pkgs = import <nixpkgs> {};
    # change out the commit hash when you want to update
    vscode-ext-hook = fetchTarball "https://github.com/blokyk/vscode-ext-hook/archive/ec870e19a24d4fa3ab70ac1c6f2a4f91b5ad57b6.tar.gz";
  in ...
  ```

  </details>

- <details>
    <summary>
      using <a href="https://wiki.nixos.org/wiki/Flakes">Flakes</a>
    </summary>

  ```nix
  {
    inputs = {
      nixpkgs.url = "https://channels.nixos.org/nixpkgs-unstable/nixexprs.tar.zst";
      vscode-ext-hook = {
        url = "github:blokyk/vscode-ext-hook";
        flake = false;
      };
    };
  }
  ```

  </details>

Once you have the source code, you can simply import it like this:

```nix
let
  pkgs = ...;
  vscode-ext-hook = import vscode-ext-hook-src { inherit pkgs; };
in ...
```

It is slightly recommended to pass your own instance of nixpkgs here; although
`vscode-ext-hook` will fallback on a pinned version if you forego the
`inherit pkgs`, that version might not always be up-to-date, and can thus cause
unnecessary rebuilds.

## Support

This should work with both vscode and vscodium; if on NixOS, both the normal and
the `-fhs` variants are supported, but **not** `pkgs.vscode-with-extensions` nor
`pkgs.vscode-utils.vscodeWithConfiguration` (they will _not_ work at all).

Note that unfortunately I only use vscode for now, so I can't ensure it'll
always keep working for vscodium. If you're a vscodium user, please open an
issue if it ever breaks, I'll get on it as quickly as possible!

Currently, only Linux is supported, not macOS. I have no idea if macOS works,
and I have no way to test it. ¯\\\_(ツ)\_/¯

## Contributing

If you encounter any bug or have any question, don't hesitate to open an issue.
This is a side-side-side project, but I'll try to review PRs if any! (but please
no AI slop, [as it will be swiftly ignored](https://gist.github.com/blokyk/312a9c8f6fe8511e2f2358a416f1a3f2).)

[^1]: in reality, this also includes a small wrapper that gets added to the
PATH to run vscode/vscodium with the right extensions. this is due to an
unfortunate limitation of the intersection between setup hooks and `nix-shell`:
they can't easily change or even query the user's PATH, which is required to
override vscode if it exists. sucks :(
