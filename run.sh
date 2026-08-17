#!/usr/bin/env bash
# Godot needs writable data/cache dirs; keep them inside the project.
export XDG_DATA_HOME=/workspace/.godot-home
export XDG_CACHE_HOME=/workspace/.godot-home/cache
export XDG_CONFIG_HOME=/workspace/.godot-home/config
mkdir -p "$XDG_DATA_HOME" "$XDG_CACHE_HOME" "$XDG_CONFIG_HOME"
exec godot --headless --path /workspace "$@"
