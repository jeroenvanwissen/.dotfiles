#!/usr/bin/env zsh
# shellcheck shell=bash
# Homebrew (macOS)
if [ -x /opt/homebrew/bin/brew ]; then
  eval "$(/opt/homebrew/bin/brew shellenv)"
fi

# Docker Desktop CLI tools (installed by Docker Desktop on macOS)
if [ -d "$HOME/.docker/bin" ]; then
  export PATH="$PATH:$HOME/.docker/bin"
fi
