# AGENTS.md

This file contains essential guidance for agents working in this repository. It answers "Would an agent likely miss this without help?" If not, it's omitted.

## Setup & Environment

- No special setup required beyond standard dotfiles repository conventions.
- Uses standard shell configurations with zsh and bash support.

## Commands

- `make install` - installs or updates dotfiles symlinked into home directory
- `make uninstall` - removes the dotfiles symlinks from home directory
- `make update` - updates the dotfiles to latest version from git repo

## Architecture & Structure

- Root of the repository contains all dotfiles and their corresponding configuration files.
- Symlinking is handled through a Makefile with install/uninstall/update targets.

## Testing & Verification

- No automated tests are implemented for this repository. Manual verification is required.
- To verify installation, check that symlinks are correctly created in home directory.

## Framework or Toolchain Quirks

- None identified yet; this repository is focused on simple dotfile management using shell scripting and symlinking.

## Repo-Specific Style or Workflow Conventions

- Minimalist approach to configuration - aims for clean, minimal setup without over-complication.
- Relies purely on standard file linking mechanisms provided by the operating system.

## Important Constraints from Existing Instruction Sources

- The repository is designed for personal use and may not work correctly in other environments due to hardcoded paths.