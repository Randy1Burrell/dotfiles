{ config, pkgs, lib, homeDirectory, githubUser, nixpkgs-opencode, user, ... }:

let
  # Apple is migrating several Mac-only listings to new universal App Store
  # IDs. Keep MAS activation disabled until the remaining IDs have been
  # verified; existing App Store applications are left installed and can
  # continue updating through the App Store UI.
  enableMacAppStoreApps = false;

  # Define the content of your file as a derivation
  myEmacsLauncher = pkgs.writeScript "emacs-launcher.command" ''
    #!/bin/sh
    emacsclient -c -n &
  '';

  additionalFiles = import ./files.nix { inherit user config pkgs; };

  switchCommand = pkgs.writeShellScriptBin "switch" ''
    set -euo pipefail

    model="$(/usr/sbin/sysctl -n hw.model)"
    case "$model" in
      Mac13,1|Mac13,2) role=studio ;;
      MacBookPro18,[1-4]) role=laptop ;;
      *)
        echo "Unsupported Mac model: $model" >&2
        exit 1
        ;;
    esac

    gid="$(/usr/bin/dscl . -read /Groups/nixbld PrimaryGroupID | ${pkgs.gawk}/bin/awk '{print $2}')"
    case "$gid" in
      30000) profile="aarch64-darwin" ;;
      350) profile="aarch64-darwin-gid350" ;;
      *)
        echo "Unexpected nixbld GID: $gid (expected 30000 or 350)" >&2
        exit 1
        ;;
    esac

    flake_dir="''${DOTFILES_FLAKE:-}"
    if [ -z "$flake_dir" ]; then
      if [ -f ./flake.nix ]; then
        flake_dir="$PWD"
      else
        flake_dir="$(${pkgs.git}/bin/git rev-parse --show-toplevel 2>/dev/null || true)"
      fi
    fi
    if [ -z "$flake_dir" ] || [ ! -f "$flake_dir/flake.nix" ]; then
      echo "Run switch inside your Nix repository, or set DOTFILES_FLAKE=/path/to/repo" >&2
      exit 1
    fi
    flake_dir="$(cd "$flake_dir" && pwd -P)"

    rebuild="$(command -v darwin-rebuild || true)"
    if [ -z "$rebuild" ]; then
      echo "darwin-rebuild was not found in PATH" >&2
      exit 1
    fi

    export DOTFILES_AI_ROLE="$role"
    export DOTFILES_DARWIN_USER="''${DOTFILES_DARWIN_USER:-$(/usr/bin/id -un)}"
    export DOTFILES_DARWIN_HOME="''${DOTFILES_DARWIN_HOME:-$HOME}"
    export DOTFILES_GITHUB_USER="''${DOTFILES_GITHUB_USER:-}"

    echo "Mac: $model | AI role: $role | Darwin target: $profile"
    (cd "$flake_dir" && "$rebuild" build --impure --flake ".#$profile" "$@")
    cd "$flake_dir"
    exec /usr/bin/sudo /usr/bin/env \
      DOTFILES_AI_ROLE="$DOTFILES_AI_ROLE" \
      DOTFILES_DARWIN_USER="$DOTFILES_DARWIN_USER" \
      DOTFILES_DARWIN_HOME="$DOTFILES_DARWIN_HOME" \
      DOTFILES_GITHUB_USER="$DOTFILES_GITHUB_USER" \
      "$rebuild" switch --impure --flake ".#$profile" "$@"
  '';

in
{
  imports = [
    ./dock
  ];

  # It me
  users.users.${user} = {
    name = "${user}";
    home = homeDirectory;
    isHidden = false;
    shell = pkgs.zsh;
  };

  homebrew = {
    enable = true;
    enableZshIntegration = true;
    # Homebrew 6 requires the explicit `install` subcommand before accepting
    # --force-cleanup. Keep formula and cask cleanup non-interactive, but never
    # remove Mac App Store applications: `mas list` cannot tell whether an app
    # was installed by this configuration, the App Store UI, or an MDM.
    onActivation = {
      # The store taps in taps-env are read-only nixpkgs snapshots without .git
      # metadata, so brew's automatic `brew update` during activation always
      # fails against them with ".git: Permission denied". Leave auto-update
      # off; tap contents update with nixpkgs itself.
      autoUpdate = false;
      upgrade = true;
      cleanup = "zap";
      extraEnv.HOMEBREW_BUNDLE_CLEANUP_NO_MAS = "1";
      extraFlags = [ "install" "--force-cleanup" ];
    };


    taps = [
      "homebrew/core"
      "homebrew/cask"
      {
        name = "jundot/omlx";
        clone_target = "https://github.com/jundot/omlx";
        trusted = true;
      }
      {
        name = "mikesplain/omlx";
        clone_target = "https://github.com/mikesplain/homebrew-omlx";
        trusted = true;
      }
    ];

    casks = (pkgs.callPackage ./casks.nix { }) ++ [
      "mikesplain/omlx/omlx"
    ];

    brews = (pkgs.callPackage ./brews.nix { }) ++ [
      # {
      #   name = "jundot/omlx/omlx";
      #   trusted = true;
      # }
    ];


    # These app IDs are from using the mas CLI app
    # mas = mac app store
    # https://github.com/mas-cli/mas
    #
    # $ nix shell nixpkgs#mas
    # $ mas search <app name>
    #
    # Apps already declared in casks.nix must not also be listed here. Homebrew
    # Bundle tracks casks and Mac App Store receipts separately and would try to
    # install a second copy of the same application.
    masApps = lib.optionalAttrs enableMacAppStoreApps {
      "1Password for Safari" = 1569813296;
      "Docs for Developers" = 1411232591;
      "GarageBand" = 682658836;
      "Grammarly for Safari" = 1462114288;
      "Keynote" = 361285480;
      "LG Screen Manager" = 1142051783;
      "LimeChat" = 414030210;
      "Microsoft Remote Desktop" = 1295203466;
      "Numbers" = 361304891;
      "WhatsApp" = 310633997;
      "Xcode" = 497799835;
      "Yubico Authenticator" = 1497506650;
      # "WireGuard" = 1451685025;
      # "Microsoft Word" = 462054704;
      # "Microsoft Excel" = 462058435;
      # "Microsoft PowerPoint" = 462062816;
      # "Microsoft Outlook" = 985367838;
      # "Microsoft OneNote" = 784801555;
      # "One Drive" = 823766827;
    };
  };

  # Enable home-manager
  home-manager =
    let
      # The switch wrapper detects Apple hardware and passes the role to
      # Home Manager. A direct rebuild without that variable still imports
      # ai.nix and enables Ollama with role = "none".
      requestedRole = builtins.getEnv "DOTFILES_AI_ROLE";
      aiRole =
        if builtins.elem requestedRole [ "studio" "laptop" ]
        then requestedRole else "none";

      requestedDefaultModel = builtins.getEnv "DOTFILES_AI_DEFAULT_MODEL";

      defaultModelFor = role:
        if role == "studio"
        then "qwen3.5:27b"
        else "qwen3.5:9b";

      defaultModel =
        if requestedDefaultModel != ""
        then requestedDefaultModel
        else defaultModelFor aiRole;
    in
    {
      extraSpecialArgs = {
        inherit nixpkgs-opencode;
        role = aiRole;
        inherit defaultModel;
      };
      backupFileExtension = "bk";
      useGlobalPkgs = true;
      useUserPackages = true;
      verbose = true;
      users.${user} = { pkgs, config, lib, role, ... }:
        let
          sharedFiles = import ../shared/files.nix { };
        in
        {
          # Always load the AI configuration on both Apple Silicon Macs.
          # Machine-specific settings are selected using the role passed
          # through Home Manager's extraSpecialArgs above.
          imports = [
            ../shared/emacs-repository.nix
            ../shared/gpg-agent.nix
            (import ./ai.nix { inherit role; })
            (import ./opencode.nix { inherit role; })
          ];

          home = {
            # This is an internal compatibility configuration for home-manager,
            # only to be changed under very careful conditions.
            sessionVariables = {
              EDITOR = "emacsclient -t";
              GITHUB_USER = githubUser;
              AI_NODE_ROLE = role;
              AI_DEFAULT_MODEL = defaultModel;
            };

            enableNixpkgsReleaseCheck = false;
            file = sharedFiles // additionalFiles;
            packages = (pkgs.callPackage ./packages.nix { }) ++ [ switchCommand ];

            stateVersion = "23.11";
          };

          targets.darwin = {
            copyApps.enable = true;
            linkApps.enable = false;
          };

          programs = lib.recursiveUpdate
            (import ../shared/home-manager.nix {
              inherit config githubUser pkgs lib;
            })
            {
              zsh.shellAliases.switch = lib.mkForce
                "${switchCommand}/bin/switch";

              emacs = {
                enable = true;
                package = pkgs.emacs;

                extraPackages = epkgs: [
                  epkgs.gptel
                  epkgs.agent-shell
                ];
                extraConfig = ''
                  (with-eval-after-load 'gptel
                    (let* ((hardware
                            (string-trim
                             (shell-command-to-string
                              "/usr/sbin/sysctl -n hw.model")))

                           (model
                            (if (string-prefix-p "Mac13,1" hardware)
                                "Qwen4-35B-A3B-6bit"
                              "Qwen3.5-9B-MLX-4bit")))

                      (setq gptel-backend
                            (gptel-make-openai
                             "oMLX"
                             :host "127.0.0.1:8000"
                             :protocol "http"
                             :endpoint "/v1/chat/completions"
                             :stream t

                             ;; Use the real key from the environment or
                             ;; Emacs auth-source; no secrets enter Nix.
                             :key
                             (lambda ()
                               (or (getenv "OMLX_API_KEY")
                                   (auth-source-pick-first-password
                                    :host "127.0.0.1"
                                    :port "8000"
                                    :user "omlx")
                                   "none"))

                             :models (list model)))

                      (setq gptel-model model)))
                '';
              };
            };

          # Marked broken Oct 20, 2022 check later to remove this
          # https://github.com/nix-community/home-manager/issues/3344
          manual.manpages.enable = false;
        };
    };

  # file.".zshrc".force = true;
  # Fully declarative dock using the latest from Nix Store
  local = {
    dock = {
      enable = true;
      entries = [
        # { path = "/System/Applications/Messages.app/"; }
        # { path = "/Applications/Launchpad.app/"; }
        { path = "/Applications/Mission Control.app/"; }
        { path = "/Applications/Setapp/Spark\ Mail.app/"; }
        { path = "/Applications/Setapp/Noteplan.app/"; }
        { path = "/System/Cryptexes/App/System/Applications/Safari.app/"; }
        { path = "/Applications/Google\ Chrome.app/"; }
        { path = "/Applications/Slack.app/"; }
        # { path = "${pkgs.alacritty}/Applications/Alacritty.app/"; }
        {
          path = "${config.users.users.${user}.home}/.local/share/";
          section = "others";
          options = "--sort name --view grid --display folder";
        }
        {
          path = "${config.users.users.${user}.home}/downloads";
          section = "others";
          options = "--sort name --view grid --display stack";
        }
        {
          path = "/Applications/setapp";
          section = "others";
          options = "--sort name --view grid --display stack";
        }
      ];
    };
  };
}
