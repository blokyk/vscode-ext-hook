{
  lib,
  path, # the path of this nixpkgs instance

  linkFarm,
  writeShellApplication,

  curl,
  jq,
}:
let
  wrapper = writeShellApplication {
    name = "vscode-extensions-wrapper.sh";
    text = builtins.readFile ./wrapper.sh;
    runtimeInputs = [ install-vscode-ext ];
    inheritPath = true; # VERY important
  };

  hook = writeShellApplication {
    name = "vscode-extensions-hook.sh";
    text = builtins.readFile ./hook.sh;
    runtimeInputs = [ jq ];
    inheritPath = true; # VERY important
  };

  install-vscode-ext = writeShellApplication {
    name = "install-vscode-ext";
    text = builtins.readFile ./install-ext.sh;
    runtimeInputs = [ curl jq ];
    runtimeEnv.nixpkgsPath = "${toString path}";
    inheritPath = true; # so that we inherit the ambiant nix impl
  };
in
linkFarm "vscode-ext-hook" [
  {
    name = "bin/code";
    path = lib.getExe wrapper;
  }
  {
    name = "bin/codium";
    path = lib.getExe wrapper;
  }
  {
    name = "nix-support/setup-hook";
    path = lib.getExe hook;
  }
]
