extends SceneTree

## Reads a fitted belief table back (L3 6.2.3) — the check that the numbers the
## agent will score against are the numbers the physics layer produced.
##
##   godot --headless --script tools/belief_dump.gd -- --table pass_success
##   godot --headless --script tools/belief_dump.gd -- --table shot_value --at 12,0,0,60
##
## --at prints one interpolated lookup; with no --at, prints a slice across the
## first two axes at the last cell of the others (the unpressured, mid-skill
## corner for the grids that ship), plus the widest confidence interval in the
## table, which is the number that says whether it was fitted at enough trials.

func _initialize() -> void:
	var args := Cli.parse(OS.get_cmdline_user_args())
	var name := Cli.s(args, "table", "pass_success")
	var path := "res://sim/ai/tables/%s.json" % name
	var v: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(v) != TYPE_DICTIONARY:
		print("no table at %s — run tools/fit_beliefs.gd" % path)
		quit(1)
		return
	var t: Dictionary = v
	print("%s  spec=%s  trials/cell=%d  sha=%s  flagged=%d" % [
		name, t.get("spec", "?"), int(t.get("trials_per_cell", 0)),
		t.get("git_sha", "?"), int(t.get("flagged", 0))])

	if args.has("at"):
		var q := PackedFloat32Array()
		for s in Cli.s(args, "at").split(","):
			q.append(float(s))
		print("lookup %s -> %.4f" % [q, Belief.lookup(name, q)])
		quit(0)
		return

	var axes: Array = t["axes"]
	var dims := PackedInt32Array()
	for a in axes:
		dims.append((a["values"] as Array).size())
	var cells: Array = t["cells"]
	var halves: Array = t.get("cell_half", [])
	# fixed coordinates for every axis after the first two
	var fixed := PackedInt32Array()
	for i in range(2, axes.size()):
		fixed.append(dims[i] - 1)
	var fixed_desc := PackedStringArray()
	for i in range(2, axes.size()):
		fixed_desc.append("%s=%s" % [axes[i]["id"], axes[i]["values"][fixed[i - 2]]])
	print("slice at %s" % ", ".join(fixed_desc))
	var head := PackedStringArray(["%-10s" % axes[0]["id"]])
	for j in range(dims[1]):
		head.append("%7s" % String.num(float(axes[1]["values"][j]), 1))
	print(" ".join(head))
	for i in range(dims[0]):
		var row := PackedStringArray(["%-10s" % String.num(float(axes[0]["values"][i]), 1)])
		for j in range(dims[1]):
			var coords := PackedInt32Array([i, j])
			coords.append_array(fixed)
			row.append("%7.3f" % float(cells[_flat(coords, dims)]))
		print(" ".join(row))

	var worst := 0.0
	for h in halves:
		worst = maxf(worst, float(h))
	print("widest 95%% half-width in the table: %.3f" % worst)
	quit(0)

static func _flat(coords: PackedInt32Array, dims: PackedInt32Array) -> int:
	var f := 0
	for i in range(dims.size()):
		f = f * dims[i] + coords[i]
	return f
