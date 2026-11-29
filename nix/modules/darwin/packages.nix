{ pkgs }:

let
  sharedPackages = import ../shared/packages.nix { inherit pkgs; };

  # Home Manager's programs.emacs installs an Emacs.app containing gptel.
  # Prevent a second Emacs.app coming from shared home.packages on macOS.
  isEmacsApplication = package:
    builtins.elem (pkgs.lib.getName package) [
      "emacs"
      "emacs-with-packages"
    ];
in
  builtins.filter (package: !(isEmacsApplication package)) sharedPackages
  ++ [ pkgs.dockutil ]
