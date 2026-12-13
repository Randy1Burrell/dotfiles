# Home Manager AI module for macOS.
# Imported by modules/darwin/home-manager.nix as:
#   (import ./ai.nix { inherit role; })
#
# Ollama runs as a user launchd service. A separate launchd agent
# downloads the configured model after Ollama becomes reachable.
{ role, defaultModel ? null }:
{ config, lib, pkgs, nixpkgs-opencode, ... }:

let
  # This script is installed as `ai-model-sync` on both Macs.
  # If a normal/impure-free Darwin switch supplies role="none", the
  # runtime hardware check still selects the right model.

  modelSync = pkgs.writeShellApplication {
    name = "ai-model-sync";
    runtimeInputs = [ pkgs.ollama pkgs.curl pkgs.coreutils ];

    text = ''
      set -euo pipefail

      # Nix substitutes this value at evaluation time. Store it in a shell
      # variable so ShellCheck does not see `case none in` (SC2194).
      configured_role=${lib.escapeShellArg role}
      case "$configured_role" in
        studio)
          models=("qwen3-coder:30b" "qwen3:30b-a3b" "gpt-oss:20b")
          ;;
        laptop)
          models=("qwen3.5:9b" "gpt-oss:20b")
          ;;
        none)
          case "$(/usr/sbin/sysctl -n hw.model)" in
            Mac13,[1-2])
              models=("qwen3-coder:30b" "qwen3:30b-a3b" "gpt-oss:20b")
              ;;
            MacBookPro18,[1-4])
              models=("gpt-oss:20b")
              ;;
            *)
              echo "Cannot select AI model: unknown Mac hardware." >&2
              exit 1
              ;;
          esac
          ;;
        *)
          echo "Unsupported AI role" >&2
          exit 1
          ;;
      esac

      export OLLAMA_HOST="http://127.0.0.1:11434"

      # Handle single model vs multiple models
      if [ -n "''${models:-}" ]; then
        # Process multiple models
        for model in "''${models[@]}"; do
          echo "Waiting for the Ollama server ($model) ..."
          ready=0
          for attempt in $(seq 1 120); do
            if curl --fail --silent --show-error --max-time 3 \
              "$OLLAMA_HOST/api/tags" >/dev/null 2>&1; then
              ready=1
              break
            fi
            sleep 2
          done

          if [ "$ready" -ne 1 ]; then
            echo "Ollama did not start after $attempt attempts. Check launchctl and try ai-model-sync." >&2
            exit 1
          fi

          if ollama show "$model" >/dev/null 2>&1; then
            echo "Already installed: $model"
          else
            echo "Downloading $model (first run may use many GB) ..."
            ollama pull "$model"
            echo "Successfully downloaded: $model"
          fi
        done
      else
        # Process single model (existing behavior)
        echo "Waiting for the Ollama server ($model) ..."
        ready=0
        for attempt in $(seq 1 120); do
          if curl --fail --silent --show-error --max-time 3 \
            "$OLLAMA_HOST/api/tags" >/dev/null 2>&1; then
            ready=1
            break
          fi
          sleep 2
        done

        if [ "$ready" -ne 1 ]; then
          echo "Ollama did not start after $attempt attempts. Check launchctl and try ai-model-sync." >&2
          exit 1
        fi

        if ollama show "$model" >/dev/null 2>&1; then
          echo "Already installed: $model"
        else
          echo "Downloading $model (first run may use many GB) ..."
          ollama pull "$model"
          echo "Successfully downloaded: $model"
        fi
      fi
    '';
  };


  opencodePkgs = import nixpkgs-opencode {
    system = pkgs.stdenv.hostPlatform.system;
  };

  modelId =
    if role == "studio" then
    # "Qwen3-Coder-30B-A3B-Instruct-4bit"
      "Qwen4-35B-A3B-6bit"
    else
      "Qwen3.5-9B-MLX-4bit";
in
{
  assertions = [{
    assertion = lib.elem role [ "studio" "laptop" "none" ];
    message = "AI role must be studio, laptop, or none";
  }];

  home.packages = [
    pkgs.git
    pkgs.jq
    pkgs.curl
    pkgs.ripgrep
    pkgs.fd
    pkgs.ffmpeg
    modelSync
  ];

  services.ollama = {
    enable = true;
    # host = "127.0.0.1";
    host = "0.0.0.0";
    port = 11434;
    environmentVariables = {
      OLLAMA_NUM_PARALLEL = "1";
      OLLAMA_KEEP_ALIVE = "5m";
      OLLAMA_CONTEXT_LENGTH = "32768";
    };
  };

  # Runs at login/service activation and periodically verifies that the
  # desired model exists. Successful runs do not redownload existing models.
  # A periodic retry also handles transient network failures during setup.
  launchd.agents.ai-model-sync = {
    enable = true;
    config = {
      ProgramArguments = [ (lib.getExe modelSync) ];
      RunAtLoad = true;
      StartInterval = 21600; # retry/check every 6 hours
      ProcessType = "Background";
      StandardOutPath = "${config.home.homeDirectory}/Library/Logs/ai-model-sync.out.log";
      StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/ai-model-sync.err.log";
    };
  };

  programs.opencode = {
    enable = true;
    package = opencodePkgs.opencode;

    settings = {
      "$schema" = "https://opencode.ai/config.json";

      model = "omlx/${modelId}";

      providers.omlx = {
        name = "oMLX Local";
        package = "@opencode/ai/providers/openai-compatible";

        settings = {
          baseURL = "http://127.0.0.1:8000/v1";
          apiKey = "{file:~/.config/secrets/omlx-api-key}";

        };

        models."${modelId}" = {
          modelID = modelId;
          name = modelId;

          capabilities = {
            input = [ "text" ];
            output = [ "text" ];
          };

          limit = {
            context = 65536;
            input = 57344;
            output = 8192;
          };
        };
      };
    };
  };

  home.activation.aiDirectories =
    lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      run ${pkgs.coreutils}/bin/mkdir -p \
        "$HOME/Library/Logs" \
        "$HOME/.ai-knowledge/planning" \
        "$HOME/.ai-knowledge/career" \
        "$HOME/.ai-knowledge/engineering" \
        "$HOME/.ai-knowledge/research" \
        "$HOME/.ai-knowledge/websites" \
        "$HOME/.ai-knowledge/infrastructure" \
        "$HOME/.ai-knowledge/voice" \
        "$HOME/.ai-knowledge/agents" \
        "$HOME/.ai-knowledge/approvals"
    '';
}
