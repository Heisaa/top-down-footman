extends SceneTree

## L3 6.4.2 — fit the xT value grid from a batch run's own event logs.
##
##   godot --headless --script tools/fit_xt.gd -- --run runs/reference-item5-logs --table xt_item5
##   godot --headless --script tools/fit_xt.gd -- --compare sim/ai/tables/xt_seed.json sim/ai/tables/xt_item5.json
##
## Every POSSESSION_START is one sample, labelled by the cell it started in and
## valued 1 if that team scores before the possession ends. "Before it ends" is
## the referee's own definition of a possession (5.x): a spell held by one team,
## which SPANS a dead ball when the same team retains the restart — so a goal from
## a corner is credited to the possession that won the corner, which is the
## football-correct attribution and the one the agent needs.
##
## Mirror-symmetrised across the pitch's long axis (football is left-right
## symmetric at this fidelity; it halves the variance for free) and smoothed with
## a 3x3 Gaussian, sigma 1 cell. Counts are smoothed, not rates: a cell with 8
## samples should not pull on its neighbours as hard as one with 800.
##
## INVARIANT 9: this fit is genuinely circular — the agent's decisions change the
## possessions the next fit measures. It is bounded by protocol, not by
## mathematics: freeze one grid for an item's work, refit at the item boundary,
## and stop when the max cell change falls under the tolerance.

const OUT_DIR := "sim/ai/tables"
const NX := Value.NX
const NZ := Value.NZ
## Cells thinner than this are reported, not silently trusted.
const MIN_N := 30

var _exit_code := 0

func _initialize() -> void:
	var args := Cli.parse(OS.get_cmdline_user_args())
	if args.has("compare"):
		_compare(args)
	elif args.has("run"):
		_fit(args)
	else:
		print("usage: --run <run dir> [--table <name>]  |  --compare <a.json> <b.json> [--tol 0.05]")
		_exit_code = 1
	quit(_exit_code)

# --- fitting -----------------------------------------------------------------

func _fit(args: Dictionary) -> void:
	var run := Cli.s(args, "run")
	var logs_dir := "%s/logs" % run
	var d := DirAccess.open(ProjectSettings.globalize_path("res://" + logs_dir))
	if d == null:
		print("FAIL  no logs in %s — the run must have been made with --keep-logs" % logs_dir)
		_exit_code = 1
		return
	var files := PackedStringArray()
	for f in d.get_files():
		if f.ends_with(".jsonl"):
			files.append(f)
	files.sort()
	if files.is_empty():
		print("FAIL  %s holds no .jsonl logs" % logs_dir)
		_exit_code = 1
		return

	var hits := PackedInt32Array()
	var ns := PackedInt32Array()
	hits.resize(NX * NZ)
	ns.resize(NX * NZ)
	var log_xt := {}
	var log_cfg := {}
	# goal attribution, which is the honest part of this measurement (see below)
	var tally := {"goals": 0, "own": 0, "off_possession": 0}
	var t0 := Time.get_ticks_msec()
	for i in range(files.size()):
		_count_match("%s/%s" % [logs_dir, files[i]], hits, ns, log_xt, log_cfg, tally)
		if i % 100 == 99:
			print("  %d/%d logs" % [i + 1, files.size()])

	var samples := 0
	var hit_sum := 0
	for i2 in range(NX * NZ):
		samples += ns[i2]
		hit_sum += hits[i2]
	if samples == 0:
		print("FAIL  no POSSESSION_START events in %d logs" % files.size())
		_exit_code = 1
		return

	var mir_hits := _mirror(hits)
	var mir_ns := _mirror(ns)
	var cells := _smooth_rates(mir_hits, mir_ns)
	var halves := PackedFloat32Array()
	var thin := 0
	for i3 in range(NX * NZ):
		var n := maxi(mir_ns[i3], 1)
		var iv := Stats.wilson(mir_hits[i3], n)
		halves.append((iv.y - iv.x) * 0.5)
		if mir_ns[i3] < MIN_N:
			thin += 1

	var manifest := Comparison.load_manifest(run)
	var name := Cli.s(args, "table", "xt_%s" % run.get_file())
	var table := {
		"table": name,
		"kind": "xt",
		"source": "fit",
		"dims": [NX, NZ],
		"extent": [Pitch.LENGTH, Pitch.WIDTH],
		"order": "flat index = cx * nz + cz, attack-normalised: cx counts up the pitch towards the goal being attacked, cz across it",
		"definition": "P(the team holding the ball scores before this possession ends), by the cell the possession started in",
		"fitted_from": run,
		"matches": files.size(),
		"possessions": samples,
		"goals_in_possession": hit_sum,
		"goals_logged": int(tally["goals"]),
		"goals_own": int(tally["own"]),
		"goals_off_possession": int(tally["off_possession"]),
		"base_rate": snappedf(float(hit_sum) / float(samples), 0.00001),
		"mirrored": true,
		"smoothing": {"kernel": "gaussian_3x3", "sigma_cells": 1.0, "of": "counts"},
		"min_cell_n": MIN_N,
		"thin_cells": thin,
		# provenance of the RUN, not of this tool: a grid is only comparable to
		# another grid fitted from a run with the same config and pinning (6.4.3)
		"run_git_sha": manifest.get("git_sha", "?"),
		"run_config": manifest.get("config", "?"),
		"run_config_hash": manifest.get("config_hash", "?"),
		"run_pinning": manifest.get("pinning", "?"),
		"run_xt_table": manifest.get("xt_table", log_xt.keys()[0] if not log_xt.is_empty() else "?"),
		"git_sha": Cli.git_sha(),
		"cells": _f32(cells),
		"cell_n": _i32(mir_ns),
		"cell_hits": _i32(mir_hits),
		"cell_half": _f32(halves),
	}
	var path := "%s/%s.json" % [OUT_DIR, name]
	_write_json(path, table)

	print("")
	print("fit %s from %d matches in %s" % [name, files.size(), run])
	print("  %d possessions, %d ended in a goal for the team holding the ball" % [samples, hit_sum])
	print("  base rate %.4f, %d of %d cells under %d samples after mirroring" % [
		float(hit_sum) / float(samples), thin, NX * NZ, MIN_N])
	# A grid fitted this way is a LOWER BOUND on threat, and by a share worth
	# printing every time rather than deriving from a suspiciously low base rate.
	# Own goals belong to nobody's threat; the rest were scored by a team that had
	# won the ball but had not yet been awarded possession (the referee needs 45
	# ticks of holding, 5.x), which is to say: in transition.
	var gl := maxi(int(tally["goals"]), 1)
	print("  %d goals logged: %d inside a possession by the scoring team (%.0f%%), %d own goals, %d in transition" % [
		int(tally["goals"]), hit_sum, 100.0 * float(hit_sum) / float(gl),
		int(tally["own"]), int(tally["off_possession"])])
	if log_xt.size() > 1:
		print("  WARNING: the logs name %d different value grids (%s) — the run is not one experiment" % [
			log_xt.size(), ", ".join(PackedStringArray(log_xt.keys()))])
	if log_cfg.size() > 1:
		print("  WARNING: the logs name %d different config hashes — the run is not one experiment" % log_cfg.size())
	print("  wrote %s in %.1f s" % [path, float(Time.get_ticks_msec() - t0) / 1000.0])
	print("")
	_render(cells, "fitted grid (x1000)")

## One match log: walk the events in order, hold the open possession, and label
## it when it closes. Returns the number of GOAL events seen, so the caller can
## check that the possession bookkeeping is not quietly dropping goals.
func _count_match(path: String, hits: PackedInt32Array, ns: PackedInt32Array,
		log_xt: Dictionary, log_cfg: Dictionary, tally: Dictionary) -> void:
	var log := EventLog.read_jsonl("res://" + path)
	if not log.header.is_empty():
		log_xt[String(log.header.get("xt_table", "?"))] = true
		log_cfg[String(log.header.get("config_hash", "?"))] = true
	var open_cell := -1
	var open_team := -1
	var scored := false
	for e in log.events:
		var ty := String(e["type"])
		if ty == EventTypes.POSSESSION_START:
			if open_cell >= 0:
				ns[open_cell] += 1
				if scored:
					hits[open_cell] += 1
			var p: Array = e["pos"]
			open_team = int(e["team"])
			open_cell = Value.cell_of(Vector3(float(p[0]), float(p[1]), float(p[2])), open_team)
			scored = false
		elif ty == EventTypes.GOAL:
			tally["goals"] = int(tally["goals"]) + 1
			# the GOAL event carries the team CREDITED with the goal, so an own
			# goal correctly counts against the team that was on the ball
			if bool(e["data"].get("own_goal", false)):
				tally["own"] = int(tally["own"]) + 1
			elif open_cell >= 0 and int(e["team"]) == open_team:
				scored = true
			else:
				tally["off_possession"] = int(tally["off_possession"]) + 1
	if open_cell >= 0:
		ns[open_cell] += 1
		if scored:
			hits[open_cell] += 1

## Fold the grid onto itself across the long axis. Both halves keep the combined
## count, so the table stays a full 16x10 the agent can index directly.
func _mirror(v: PackedInt32Array) -> PackedInt32Array:
	var out := PackedInt32Array()
	out.resize(NX * NZ)
	for cx in range(NX):
		for cz in range(NZ):
			out[cx * NZ + cz] = v[cx * NZ + cz] + v[cx * NZ + (NZ - 1 - cz)]
	return out

## 3x3 Gaussian over COUNTS, sigma 1 cell, renormalised at the boundary. Rates
## are then hits/n per cell, which weights each neighbour by how much it knows.
func _smooth_rates(hits: PackedInt32Array, ns: PackedInt32Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(NX * NZ)
	for cx in range(NX):
		for cz in range(NZ):
			var wh := 0.0
			var wn := 0.0
			for dx in range(-1, 2):
				for dz in range(-1, 2):
					var x := cx + dx
					var z := cz + dz
					if x < 0 or x >= NX or z < 0 or z >= NZ:
						continue
					var w := exp(-0.5 * float(dx * dx + dz * dz))
					wh += w * float(hits[x * NZ + z])
					wn += w * float(ns[x * NZ + z])
			out[cx * NZ + cz] = 0.0 if wn < 1e-6 else wh / wn
	return out

# --- comparison --------------------------------------------------------------

## 6.4.3: refit at each item boundary and stop when the max cell change is under
## the tolerance. Absolute change is reported alongside relative because a cell
## that moves from 0.002 to 0.004 is a 100% change and means nothing.
func _compare(args: Dictionary) -> void:
	var rest: Array = args["_"]
	var pa := Cli.s(args, "compare")
	var pb := String(rest[0]) if not rest.is_empty() else ""
	if pb.is_empty():
		print("usage: --compare <a.json> <b.json> [--tol 0.05]")
		_exit_code = 1
		return
	var a := _read_cells(pa)
	var b := _read_cells(pb)
	if a.is_empty() or b.is_empty():
		_exit_code = 1
		return
	var tol := Cli.f(args, "tol", 0.05)
	var max_abs := 0.0
	var max_abs_cell := 0
	var max_rel := 0.0
	var max_rel_cell := 0
	var sum_abs := 0.0
	var thirds := [0.0, 0.0, 0.0]
	var thirds_n := [0, 0, 0]
	var over := 0
	for i in range(NX * NZ):
		var d := absf(b[i] - a[i])
		sum_abs += d
		if d > max_abs:
			max_abs = d
			max_abs_cell = i
		# relative change against the larger of the two, floored at the grid's own
		# mean so a near-zero cell cannot dominate the verdict
		var denom := maxf(maxf(a[i], b[i]), 0.001)
		var rel := d / denom
		if rel > max_rel:
			max_rel = rel
			max_rel_cell = i
		if rel > tol:
			over += 1
		var third := mini(int(i / NZ) / (NX / 3), 2)
		thirds[third] += d
		thirds_n[third] += 1
	print("compare %s -> %s" % [pa, pb])
	print("  mean |change| %.4f   max |change| %.4f at %s" % [
		sum_abs / float(NX * NZ), max_abs, _cell_name(max_abs_cell)])
	print("  max relative change %.1f%% at %s   (%d of %d cells over the %.0f%% tolerance)" % [
		max_rel * 100.0, _cell_name(max_rel_cell), over, NX * NZ, tol * 100.0])
	for t in range(3):
		print("  %-14s mean |change| %.4f" % [
			["defensive third", "middle third", "final third"][t],
			thirds[t] / float(maxi(thirds_n[t], 1))])
	var diff := PackedFloat32Array()
	for i2 in range(NX * NZ):
		diff.append(b[i2] - a[i2])
	print("")
	_render(diff, "change b - a (x1000)")
	if over == 0:
		print("CONVERGED: no cell moved more than %.0f%%" % [tol * 100.0])
	else:
		print("NOT CONVERGED: %d cells moved more than %.0f%% — refit again at the next boundary" % [
			over, tol * 100.0])

func _read_cells(path: String) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var txt := FileAccess.get_file_as_string("res://" + path if not path.begins_with("res://") else path)
	if txt.is_empty():
		print("FAIL  cannot read %s" % path)
		return out
	var v: Variant = JSON.parse_string(txt)
	if typeof(v) != TYPE_DICTIONARY:
		print("FAIL  %s is not a JSON object" % path)
		return out
	var raw: Array = (v as Dictionary).get("cells", [])
	if raw.size() != NX * NZ:
		print("FAIL  %s has %d cells, expected %d" % [path, raw.size(), NX * NZ])
		return out
	for x in raw:
		out.append(float(x))
	return out

# --- output ------------------------------------------------------------------

## The grid printed the way it is played: the attacked goal on the right.
func _render(cells: PackedFloat32Array, title: String) -> void:
	print("%s — own goal left, attacked goal right" % title)
	var head := "      "
	for cx in range(NX):
		head += "%6.0f" % ((cx + 0.5) * Pitch.LENGTH / float(NX))
	print(head)
	for cz in range(NZ):
		var line := "z%4.0f" % ((cz + 0.5) * Pitch.WIDTH / float(NZ))
		for cx in range(NX):
			line += "%6.1f" % (cells[cx * NZ + cz] * 1000.0)
		print(line)

func _cell_name(i: int) -> String:
	var cx := int(i / NZ)
	var cz := i % NZ
	return "x=%.0f z=%.0f (cx %d, cz %d)" % [
		(cx + 0.5) * Pitch.LENGTH / float(NX), (cz + 0.5) * Pitch.WIDTH / float(NZ), cx, cz]

static func _f32(v: PackedFloat32Array) -> Array:
	var out: Array = []
	for x in v:
		out.append(snappedf(x, 0.00001))
	return out

static func _i32(v: PackedInt32Array) -> Array:
	var out: Array = []
	for x in v:
		out.append(x)
	return out

func _write_json(path: String, data: Dictionary) -> void:
	var full := "res://" + path
	var dir := full.get_base_dir()
	if not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(dir)):
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	var f := FileAccess.open(full, FileAccess.WRITE)
	if f == null:
		push_error("cannot write %s" % full)
		return
	f.store_string(JSON.stringify(data, "  "))
	f.close()
