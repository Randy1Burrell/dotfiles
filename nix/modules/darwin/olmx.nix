{ config, pkgs, ... }:

let
  homeDir = config.home.homeDirectory;
  modelDir = "${homeDir}/.omlx/models";

  # Use Nix-managed Python, not Homebrew Python.
  python = pkgs.python3.withPackages (ps: [
    ps.huggingface-hub
  ]);

  modelSync = pkgs.writeShellApplication {
    name = "omlx-model-sync";

    runtimeInputs = [ python ];

    text = ''
      # Select model using hardware identity at runtime.
      hardware=$(/usr/sbin/sysctl -n hw.model)

      case "$hardware" in
        Mac13,1)
          repo="mlx-community/Qwen3-Coder-30B-A3B-Instruct-4bit"
          revision="6e302ea604ad9ab206367e2c501d1571023e7b6d"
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

in
{
  home.packages = [
    modelSync
  ];

  # Download at login and check once a day.
  # This is separate from the Nix build and activation.
  launchd.agents.omlx-model-sync = {
    enable = true;

    config = {
      ProgramArguments = [
        "${modelSync}/bin/omlx-model-sync"
      ];

      RunAtLoad = true;
      StartInterval = 86400;

      StandardOutPath =
        "${homeDir}/Library/Logs/omlx-model-sync.log";

      StandardErrorPath =
        "${homeDir}/Library/Logs/omlx-model-sync.err.log";
    };
  };
}
