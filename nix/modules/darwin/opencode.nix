{ role, ... }:

let
  modelId =
    if role == "studio" then
      "Qwen3-Coder-30B-A3B-Instruct-4bit"
    else
      "Qwen3.5-9B-MLX-4bit";
in
{ }
