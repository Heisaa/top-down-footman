extends SceneTree

## L3 6.2 — the belief-fitting pipeline.
##
##   godot --headless --script tools/fit_beliefs.gd -- --all
##   godot --headless --script tools/fit_beliefs.gd -- --spec pass_grid --trials 20
##
## Sweeps a `fit_only` scenario across its declared grid (6.2.2), one derived
## spec per cell, and writes a lookup table the agent can read in microseconds
## (6.2.3). Forks one process per available CPU, like the batch runner — the work
## is embarrassingly parallel and GDScript has no useful threading for it.
##
## INVARIANT 9: only `belief_source` scenarios are fitted, and those may pin
## nothing above layer 4, so the fit is one-directional and terminates.
##
## Exit code is non-zero when more than FLAG_SHARE of cells are too noisy to
## trust — a table fitted from noise is worse than a hand-written constant.

const OUT_DIR := "sim/ai/tables"
const TMP_DIR := "runs/.fit"
## A cell whose 95% half-width is wider than this is written but flagged.
const FLAG_HALF := 0.08
const FLAG_SHARE := 0.05

func _initialize() -> void:
	var args := Cli.parse(OS.get_cmdline_user_args())
	if Cli.b(args, "worker"):
		_run_worker(args)
	else:
		_run_parent(args)
	quit(_exit_code)

var _exit_code := 0

# --- worker ------------------------------------------------------------------

func _run_worker(args: Dictionary) -> void:
	var spec := _spec_named(Cli.s(args, "spec"))
	if spec == null:
		push_error("unknown spec")
		return
	var runner := ScenarioRunner.new()
	if args.has("config"):
		runner.base_config = Cli.load_config(args)
	var seed_base := Cli.i(args, "seed-base", 7000)
	var per_cell := Cli.i(args, "trials", 0)
	if per_cell <= 0:
		per_cell = spec.sweep.trials_per_cell
	var success := String(spec.fit.get("success", ""))
	var press_field := String(spec.fit.get("pressure_field", ""))
	var from := Cli.i(args, "from", 0)
	var to := Cli.i(args, "to", 0)
	var index := Cli.i(args, "index", 0)
	var out := Cli.s(args, "out", TMP_DIR)
	var cells: Array = []
	var t_start := Time.get_ticks_msec()
	for ci in range(from, to):
		var cell := spec.derive_cell(spec.sweep.coords_of(ci))
		var hits := 0
		var press_sum := 0.0
		var press_n := 0
		for k in range(per_cell):
			var t := runner.run_one(cell, RngBank.trial_seed(seed_base, cell.id, k))
			if t.outcome == success:
				hits += 1
			if not press_field.is_empty():
				var pv := _pressure_of(t, press_field)
				if pv >= 0.0:
					press_sum += pv
					press_n += 1
		cells.append({"index": ci, "n": per_cell, "hits": hits,
			"press_sum": press_sum, "press_n": press_n})
		_write_json("%s/progress_%d.json" % [out, index], {
			"index": index, "done": ci - from + 1, "total": to - from,
			"elapsed_s": float(Time.get_ticks_msec() - t_start) / 1000.0})
	_write_json("%s/cells_%d.json" % [out, index], {"cells": cells})

## The pressure the cell actually produced, read off the kick event. The marker
## distance is what the sweep sets; this is what the agent will be holding when
## it asks the question, and it is the coordinate the table is stored against.
func _pressure_of(t: ScenarioRunner.TrialOutcome, field: String) -> float:
	for e in t.events:
		var ty := String(e["type"])
		if ty == EventTypes.PASS or ty == EventTypes.SHOT:
			var d: Dictionary = e["data"]
			if d.has(field):
				return float(d[field])
	return -1.0

# --- parent ------------------------------------------------------------------

func _run_parent(args: Dictionary) -> void:
	var specs: Array = []
	if Cli.b(args, "all"):
		for s in ScenarioSpec.load_all():
			if s.fit_only and s.sweep != null:
				specs.append(s)
	elif args.has("spec"):
		var one := _spec_named(Cli.s(args, "spec"))
		if one != null:
			specs.append(one)
	if specs.is_empty():
		print("nothing to fit: pass --all or --spec <id>")
		_exit_code = 1
		return
	for spec in specs:
		_fit_one(spec, args)

func _fit_one(spec: ScenarioSpec, args: Dictionary) -> void:
	var errs := spec.validate()
	if not errs.is_empty():
		for e in errs:
			print("FAIL  %s" % e)
		_exit_code = 1
		return
	if not spec.belief_source:
		print("FAIL  %s: fitting a scenario that is not belief_source (INVARIANT 9)" % spec.id)
		_exit_code = 1
		return

	var cells_total := spec.sweep.cell_count()
	var per_cell := Cli.i(args, "trials", 0)
	if per_cell <= 0:
		per_cell = spec.sweep.trials_per_cell
	var seed_base := Cli.i(args, "seed-base", 7000)
	var cpus := Cli.effective_cpus()
	var workers := mini(Cli.i(args, "workers", cpus), cells_total)
	var tmp := "%s/%s" % [TMP_DIR, spec.id]
	_reset_dir(tmp)

	print("fit %s: %d cells x %d trials = %d, %d workers" % [
		spec.id, cells_total, per_cell, cells_total * per_cell, workers])
	var t0 := Time.get_ticks_msec()
	var pids: Array[int] = []
	var per := int(ceil(float(cells_total) / float(workers)))
	for w in range(workers):
		var from := w * per
		var to := mini(cells_total, from + per)
		if from >= to:
			continue
		var argv := PackedStringArray([
			"--headless", "--path", ProjectSettings.globalize_path("res://"),
			"--script", "tools/fit_beliefs.gd", "--",
			"--worker", "--spec", spec.id, "--from", str(from), "--to", str(to),
			"--index", str(w), "--out", tmp, "--seed-base", str(seed_base),
			"--trials", str(per_cell)])
		if args.has("config"):
			argv.append_array(PackedStringArray(["--config", Cli.s(args, "config")]))
		var pid := OS.create_process(OS.get_executable_path(), argv)
		if pid <= 0:
			push_error("failed to spawn fit worker %d" % w)
		else:
			pids.append(pid)
	_wait_for(pids, tmp, cells_total)

	var hits := PackedInt32Array()
	var ns := PackedInt32Array()
	var press_sum := PackedFloat32Array()
	var press_n := PackedInt32Array()
	hits.resize(cells_total)
	ns.resize(cells_total)
	press_sum.resize(cells_total)
	press_n.resize(cells_total)
	var seen := 0
	for w in range(pids.size()):
		var v: Variant = JSON.parse_string(
			FileAccess.get_file_as_string("res://%s/cells_%d.json" % [tmp, w]))
		if typeof(v) != TYPE_DICTIONARY:
			continue
		for c in (v as Dictionary)["cells"]:
			var i := int(c["index"])
			hits[i] = int(c["hits"])
			ns[i] = int(c["n"])
			press_sum[i] = float(c["press_sum"])
			press_n[i] = int(c["press_n"])
			seen += 1
	if seen != cells_total:
		print("FAIL  %s: %d of %d cells came back — a worker died" % [spec.id, seen, cells_total])
		_exit_code = 1
		return

	var rates := PackedFloat32Array()
	var halves := PackedFloat32Array()
	var flagged := 0
	for i in range(cells_total):
		var n := maxi(ns[i], 1)
		rates.append(float(hits[i]) / float(n))
		var iv := Stats.wilson(hits[i], n)
		var half := (iv.y - iv.x) * 0.5
		halves.append(half)
		if half > FLAG_HALF:
			flagged += 1

	var table := {
		"table": String(spec.fit.get("table", spec.id)),
		"spec": spec.id,
		"git_sha": Cli.git_sha(),
		"source_fingerprint": BeliefSources.fingerprint(spec.source_path),
		"seed_base": seed_base,
		"trials_per_cell": per_cell,
		"axes": _axes_payload(spec, rates, press_sum, press_n),
		"cells": _f32(rates),
		"cell_n": _i32(ns),
		"cell_half": _f32(halves),
		"flagged": flagged,
	}
	var path := "%s/%s.json" % [OUT_DIR, table["table"]]
	_write_json(path, table)
	var share := float(flagged) / float(maxi(cells_total, 1))
	print("wrote %s: %d cells, %d flagged (%.1f%%), %.1f s" % [
		path, cells_total, flagged, share * 100.0,
		float(Time.get_ticks_msec() - t0) / 1000.0])
	if share > FLAG_SHARE:
		print("FAIL  %s: %.1f%% of cells are too noisy to trust (limit %.0f%%) — raise trials_per_cell" % [
			spec.id, share * 100.0, FLAG_SHARE * 100.0])
		_exit_code = 1

## The pressure axis is stored twice: the marker distances the sweep set, and the
## pressure those distances actually produced, which is what the agent looks up
## against (6.2.3).
func _axes_payload(spec: ScenarioSpec, _rates: PackedFloat32Array,
		press_sum: PackedFloat32Array, press_n: PackedInt32Array) -> Array:
	var press_axis := String(spec.fit.get("pressure_axis", ""))
	var out: Array = []
	for ai in range(spec.sweep.axes.size()):
		var a: ScenarioSpec.SweepAxis = spec.sweep.axes[ai]
		var entry := {"id": a.id, "kind": a.kind, "values": _f32(a.values)}
		if a.id == press_axis:
			var sums := PackedFloat32Array()
			var counts := PackedInt32Array()
			sums.resize(a.values.size())
			counts.resize(a.values.size())
			for ci in range(spec.sweep.cell_count()):
				var coords := spec.sweep.coords_of(ci)
				var k := coords[ai]
				sums[k] += press_sum[ci]
				counts[k] += press_n[ci]
			var measured := PackedFloat32Array()
			for k2 in range(a.values.size()):
				measured.append(sums[k2] / float(maxi(counts[k2], 1)))
			entry["measured"] = _f32(measured)
			entry["lookup"] = "measured"
		out.append(entry)
	return out

func _wait_for(pids: Array[int], tmp: String, cells_total: int) -> void:
	var last := 0
	while true:
		var alive := 0
		for pid in pids:
			if OS.is_process_running(pid):
				alive += 1
		if alive == 0:
			return
		var now := Time.get_ticks_msec()
		if now - last > 30000:
			last = now
			var done := 0
			for w in range(pids.size()):
				var v: Variant = JSON.parse_string(
					FileAccess.get_file_as_string("res://%s/progress_%d.json" % [tmp, w]))
				if typeof(v) == TYPE_DICTIONARY:
					done += int((v as Dictionary).get("done", 0))
			print("  %d/%d cells" % [done, cells_total])
		OS.delay_msec(200)

func _spec_named(id: String) -> ScenarioSpec:
	for s in ScenarioSpec.load_all():
		if s.id == id:
			return s
	return null

func _reset_dir(path: String) -> void:
	var full := ProjectSettings.globalize_path("res://" + path)
	if DirAccess.dir_exists_absolute(full):
		var d := DirAccess.open(full)
		for f in d.get_files():
			d.remove(f)
	else:
		DirAccess.make_dir_recursive_absolute(full)

static func _f32(v: PackedFloat32Array) -> Array:
	var out: Array = []
	for x in v:
		out.append(snappedf(x, 0.0001))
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
