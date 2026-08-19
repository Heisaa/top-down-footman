class_name BeliefSources
extends RefCounted

## L3 6.2.3 — what a fitted belief table depends on.
##
## The table is fitted from the physics layer's own output, so it silently rots
## the moment that layer moves. This is the fingerprint that makes the rot
## detectable: the fitter records it in the table header, CI warns when it no
## longer matches, and the gate batch escalates the same check to a failure
## (publishing a reference run fitted against a superseded physics layer is
## exactly what INVARIANT 9 exists to prevent).

const TABLE_DIR := "res://sim/ai/tables"

## Directories whose contents move the fit.
const SOURCE_DIRS: PackedStringArray = [
	"sim/mechanics/ball", "sim/mechanics/kick", "sim/mechanics/first_touch",
	"sim/mechanics/locomotion", "sim/mechanics/interception", "sim/mechanics/gk_hands",
	# the stub decision layer is the actor in every fitting scenario: if it stops
	# attempting the pass, the table measures the stub and not the kick model
	"sim/mechanics/on_ball_decision",
]

## Individual files, and the config keys, that do the same.
const SOURCE_FILES: PackedStringArray = [
	"sim/core/reach.gd", "sim/core/strike_window.gd", "sim/core/pressure.gd",
	"sim/match/decisions.gd",
	# where a player runs for a ball, moved out of decisions.gd by 6.1.1. Every
	# fitting scenario's receiver uses it, so it moves the fit — and it would have
	# been invisible to this fingerprint if the move had not been recorded here.
	"sim/ai/pursuit.gd",
]

const CONFIG_PREFIXES: PackedStringArray = ["ball.", "kick.", "loco.", "strike.",
	"contest.", "decision."]

## `spec_path` is the fitting scenario's own file. It is included so that editing
## one grid does not mark the other table stale — a check that cries wolf is a
## check people learn to ignore.
static func fingerprint(spec_path: String = "") -> String:
	var parts := PackedStringArray()
	var files := _files()
	if not spec_path.is_empty():
		files.append(spec_path.trim_prefix("res://"))
		files.sort()
	for path in files:
		var txt := FileAccess.get_file_as_string("res://" + path)
		parts.append("%s:%s" % [path, String.num_uint64(hash(txt), 16)])
	var cfg := SimConfig.new()
	var keys: Array = SimConfig.DEFAULTS.keys()
	keys.sort()
	for k in keys:
		for pre in CONFIG_PREFIXES:
			if String(k).begins_with(pre):
				parts.append("%s=%s" % [k, str(SimConfig.DEFAULTS[k])])
				break
	return String.num_uint64(hash("|".join(parts)), 16)

## Sorted, always — a fingerprint that depends on directory listing order would
## change without the sources changing (INVARIANT 2 in spirit: no unordered
## iteration where the result matters).
static func _files() -> PackedStringArray:
	var out := PackedStringArray()
	for d in SOURCE_DIRS:
		var da := DirAccess.open(ProjectSettings.globalize_path("res://" + d))
		if da == null:
			continue
		var fs := da.get_files()
		fs.sort()
		for f in fs:
			if f.ends_with(".gd"):
				out.append("%s/%s" % [d, f])
	for f2 in SOURCE_FILES:
		out.append(f2)
	out.sort()
	return out
