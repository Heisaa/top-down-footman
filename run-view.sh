#!/usr/bin/env bash
# Watch a match. Uses a virtual display when there is no real one, so the same
# command works headless (with --shots-out) and on a desktop.
export XDG_DATA_HOME=/workspace/.godot-home
export XDG_CACHE_HOME=/workspace/.godot-home/cache
export XDG_CONFIG_HOME=/workspace/.godot-home/config
mkdir -p "$XDG_DATA_HOME" "$XDG_CACHE_HOME" "$XDG_CONFIG_HOME"
if [ -n "$DISPLAY" ]; then
  exec godot --path /workspace "$@"
fi
exec xvfb-run -a --server-args="-screen 0 1280x720x24" godot --path /workspace "$@"
