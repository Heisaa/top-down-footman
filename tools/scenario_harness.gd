extends SceneTree

## L3 1.7.10 — CLI and CI wiring.
##
##   godot --headless --script tools/scenario_harness.gd -- --all --out runs/scn-<sha>/
##   godot --headless --script tools/scenario_harness.gd -- --id shot_12m_unmarked --trials 500
##   godot --headless --script tools/scenario_harness.gd -- --layer 3
##   godot --headless --script tools/scenario_harness.gd -- --mechanic KICK
##   godot --headless --script tools/scenario_harness.gd -- --replay shot_12m_unmarked:1447
##
## --layer N is the tight loop while tuning a layer; --mechanic M is the finer
## version — every scenario that pins that mechanic real, which is what you
## actually want open while editing a model.
##
## Exit code is non-zero on any FAIL, and on UNDERPOWERED too: an unresolvable
## band is a broken test, not a soft warning.
##
## fit_only specs (L3 6.2.2) exist to produce belief-fitting data rather than to
## assert a band, so they are skipped by --all, --layer and --mechanic. Run them
## with tools/fit_beliefs.gd, or name one directly with --id.

func _initialize() -> void:
	var args := Cli.parse(OS.get_cmdline_user_args())
	var specs := _select(args)
	if specs.is_empty():
		print("no scenarios selected")
		quit(1)
		return
	if args.has("replay"):
		_replay(Cli.s(args, "replay"))
		quit(0)
		return

	var runner := ScenarioRunner.new()
	if args.has("config") or args.has("set"):
		runner.base_config = Cli.load_config(args)
	var seed_base := Cli.i(args, "seed-base", 9000)
	var trials_override := Cli.i(args, "trials", 0)
	var results: Array = []
	var failures := 0
	var t0 := Time.get_ticks_msec()
	for spec in specs:
		var res := runner.run(spec, seed_base, trials_override)
		results.append(res)
		_print_result(res)
		if not res.errors.is_empty() or not res.passed():
			failures += 1
	print("--- %d scenarios in %.1f s, %d failing ---" % [
		specs.size(), float(Time.get_ticks_msec() - t0) / 1000.0, failures])

	if args.has("out"):
		var out := Cli.s(args, "out")
		var payload := {"seed_base": seed_base, "results": []}
		for r in results:
			payload["results"].append(r.to_dict())
		_write_json("%s/scenarios.json" % out, payload)
	if args.has("compare"):
		_compare(Cli.s(args, "compare"), results)
	quit(1 if failures > 0 else 0)

func _select(args: Dictionary) -> Array:
	var all := ScenarioSpec.load_all()
	if args.has("id"):
		var want := Cli.s(args, "id")
		var out: Array = []
		for s in all:
			if s.id == want:
				out.append(s)
		return out
	if args.has("layer"):
		var layer := Cli.i(args, "layer")
		var out2: Array = []
		for s in all:
			if s.owner_layer == layer and not s.fit_only:
				out2.append(s)
		return out2
	if args.has("mechanic"):
		var m := Mechanics.id_of(Cli.s(args, "mechanic"))
		var out3: Array = []
		for s in all:
			if m >= 0 and s.pinning.is_real(m) and not s.fit_only:
				out3.append(s)
		return out3
	var out4: Array = []
	for s in all:
		if not s.fit_only:
			out4.append(s)
	return out4

func _print_result(res: ScenarioRunner.ScenarioResult) -> void:
	if not res.errors.is_empty():
		print("%-30s INVALID" % res.spec_id)
		for e in res.errors:
			print("    %s" % e)
		return
	var parts := PackedStringArray()
	var keys: Array = res.rates.keys()
	keys.sort()
	for k in keys:
		if int(res.counts[k]) == 0 and not res.band_status.has(k):
			continue
		var iv: Vector2 = res.ci[k]
		var status := String(res.band_status.get(k, ""))
		parts.append("%s %.3f [%.3f,%.3f]%s" % [k, res.rates[k], iv.x, iv.y,
			(" " + status) if not status.is_empty() else ""])
	print("%-30s n=%-5d ticks~%-5.0f %s" % [res.spec_id, res.trials, res.mean_ticks, ", ".join(parts)])

## L3 1.7.9: any trial is (spec_id, trial_seed), so replaying one is loading the
## spec and re-running that seed.
func _replay(arg: String) -> void:
	var parts := arg.split(":")
	if parts.size() < 2:
		print("usage: --replay <spec_id>:<trial_seed>")
		return
	var specs := ScenarioSpec.load_all()
	for s in specs:
		if s.id != parts[0]:
			continue
		var runner := ScenarioRunner.new()
		var t := runner.run_one(s, int(parts[1]))
		print("replay %s seed=%d -> %s in %d ticks" % [s.id, int(parts[1]), t.outcome, t.ticks])
		for e in t.events:
			print("  t=%-5d %-16s p%-3d %s" % [e["t"], e["type"], e["player"], JSON.stringify(e["data"])])
		return
	print("no such scenario: %s" % parts[0])

## --compare diffs against a stored run using paired trial seeds. Scenario trials
## are short, so world states stay tightly aligned between runs and pairing keeps
## nearly its full power even for large model changes (L3 1.7.10).
func _compare(dir: String, results: Array) -> void:
	var v: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://%s/scenarios.json" % dir))
	if typeof(v) != TYPE_DICTIONARY:
		print("cannot read baseline: %s" % dir)
		return
	var base := {}
	for r in v["results"]:
		base[String(r["spec_id"])] = r
	print("--- compared with %s ---" % dir)
	for res in results:
		if not base.has(res.spec_id):
			continue
		var b: Dictionary = base[res.spec_id]
		var line := PackedStringArray()
		for k in res.rates.keys():
			var was := float(b["rates"].get(k, 0.0))
			var now := float(res.rates[k])
			if absf(now - was) < 0.0005:
				continue
			line.append("%s %+.3f" % [k, now - was])
		if not line.is_empty():
			print("%-30s %s" % [res.spec_id, ", ".join(line)])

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
