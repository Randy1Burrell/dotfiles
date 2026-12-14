# Home Manager AI module for macOS.
# Imported by modules/darwin/home-manager.nix as:
#   (import ./ai.nix { inherit role; })
#
# Two model backends are configured here:
#   - Ollama runs as a user launchd service; a separate launchd agent
#     downloads the configured Ollama models after the server becomes
#     reachable.
#   - oMLX models are MLX snapshots downloaded from Hugging Face into
#     ~/.omlx/models by a second launchd agent.
{ role }:
{ config, lib, pkgs, nixpkgs-opencode, ... }:

let
  # This script is installed as `ai-model-sync` on both Macs.
  # If a normal/impure-free Darwin switch supplies role="none", the
  # runtime hardware check still selects the right models.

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
          # models=("qwen3.5:27b" "gpt-oss:20b")
          models=()
          ;;
        laptop)
          models=("qwen3.5:9b" "gpt-oss:20b")
          ;;
        none)
          case "$(/usr/sbin/sysctl -n hw.model)" in
            Mac13,[1-2])
              models=("qwen3.5:27b" "gpt-oss:20b")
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
    '';
  };

  # oMLX model synchronization (installed as `omlx-model-sync`).
  # Downloads MLX snapshots from Hugging Face using Nix-managed Python,
  # not Homebrew Python.
  homeDir = config.home.homeDirectory;
  modelDir = "${homeDir}/.omlx/models";

  python = pkgs.python3.withPackages (ps: [
    ps.huggingface-hub
  ]);

  omlxModelSync = pkgs.writeShellApplication {
    name = "omlx-model-sync";

    runtimeInputs = [ python ];

    text = ''
      # Select model using hardware identity at runtime.
      hardware=$(/usr/sbin/sysctl -n hw.model)

      case "$hardware" in
        Mac13,1)
          repo="mlx-community/Qwen4-35B-A3B-6bit"
          revision="019909c5435af1b764de1d342cfd710d1e90fbcb"
          ;;

        MacBookPro18,1|MacBookPro18,2|MacBookPro18,3|MacBookPro18,4)
          repo="mlx-community/Qwen3.5-9B-MLX-4bit"
          revision="938d8919941c6e7efd3c7150eff7fe9d12afa631"
          ;;

        *)
          echo "Unsupported Mac hardware: $hardware" >&2
          exit 0
          ;;
      esac

      echo "Synchronizing $repo for $hardware"

      "${python}/bin/python3" - \
        "$repo" "$revision" "${modelDir}" <<'PY'
      import sys
      from pathlib import Path
      from huggingface_hub import snapshot_download

      repo, revision, root = sys.argv[1:]

      # oMLX discovers model subdirectories automatically.
      model_name = repo.rsplit("/", 1)[-1]
      target = Path(root) / model_name

      target.parent.mkdir(parents=True, exist_ok=True)

      snapshot_download(
          repo_id=repo,
          revision=revision,
          local_dir=str(target),
          max_workers=2,
      )

      if not (target / "config.json").is_file():
          raise RuntimeError("Missing model config.json")

      if not any(target.glob("*.safetensors")):
          raise RuntimeError("Model weights were not downloaded")

      print(f"Model synchronized: {target}")
      PY
    '';
  };

  opencodePkgs = import nixpkgs-opencode {
    system = pkgs.stdenv.hostPlatform.system;
  };

  modelId =
    if role == "studio" then
      "Qwen4-35B-A3B-6bit"
    else
      "Qwen3.5-9B-MLX-4bit";
in
{
  assertions = [{
    assertion = lib.elem role [ "studio" "laptop" "none" ];
    message = "AI role must be studio, laptop, or none";
  }];

  # Common CLI tools (git, curl, jq, ripgrep, fd, ffmpeg) live in the
  # shared package list; this module only installs the sync scripts.
  home.packages = [
    modelSync
    omlxModelSync
  ];

  services.ollama = {
    enable = true;
    # Bind to all interfaces so tailnet clients can reach this Mac.
    # Tailscale (MagicDNS domain: myvpn.randyburrell.net) routes
    # *.myvpn.randyburrell.net traffic to the machine's 100.x.y.z address;
    # ollama itself cannot filter by source hostname, so access control is
    # left to the tailnet ACLs.
    host = "0.0.0.0";
    port = 11434;
    environmentVariables = {
      OLLAMA_NUM_PARALLEL = "1";
      OLLAMA_KEEP_ALIVE = "5m";
      OLLAMA_CONTEXT_LENGTH = "32768";
    };
  };

  # Runs at login/service activation and periodically verifies that the
  # desired models exist. Successful runs do not redownload existing models.
  # A periodic retry also handles transient network failures during setup.
  launchd.agents.ai-model-sync = {
    enable = true;
    config = {
      ProgramArguments = [ (lib.getExe modelSync) ];
      RunAtLoad = true;
      StartInterval = 21600; # retry/check every 6 hours
      ProcessType = "Background";
      StandardOutPath = "${homeDir}/Library/Logs/ai-model-sync.out.log";
      StandardErrorPath = "${homeDir}/Library/Logs/ai-model-sync.err.log";
    };
  };

  # Download at login and check once a day.
  # This is separate from the Nix build and activation.
  launchd.agents.omlx-model-sync = {
    enable = true;

    config = {
      ProgramArguments = [ (lib.getExe omlxModelSync) ];

      RunAtLoad = true;
      StartInterval = 86400;

      StandardOutPath = "${homeDir}/Library/Logs/omlx-model-sync.log";
      StandardErrorPath = "${homeDir}/Library/Logs/omlx-model-sync.err.log";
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
