extends SceneTree

## L2 1.6 — tiered batch runner.
##
##   godot --headless --script tools/batch_runner.gd -- \
##         --tier gate --seed-base 1000 --config configs/baseline.json --out runs/2026-08-17-baseline/
##
## Forks one OS process per core (GDScript has no useful threading for this), each
## running a seed range, writing per-match metric rows plus a run manifest
## recording git sha, config hash, seed base and tier.
##
## Runs are IMMUTABLE directories: comparison is always between two named runs,
## never against a remembered number.

const TIERS := {
	"smoke": 30,        # gross breakage only; not a measurement
	"gate": 500,        # pre-merge, per-layer sign-off
	"reference": 5000,  # nightly, and before declaring a layer done
}

func _initialize() -> void:
	var args := Cli.parse(OS.get_cmdline_user_args())
	if Cli.b(args, "worker"):
		_run_worker(args)
	else:
		_run_parent(args)
	quit(0)

# --- worker ------------------------------------------------------------------

func _run_worker(args: Dictionary) -> void:
	var cfg := Cli.load_config(args)
	var seed_base := Cli.i(args, "seed-base", 1000)
	var from := Cli.i(args, "from", 0)
	var to := Cli.i(args, "to", 0)
	var out := Cli.s(args, "out")
	var index := Cli.i(args, "index", 0)
	var keep_logs := Cli.b(args, "keep-logs")
	var rows: Array = []
	var t_start := Time.get_ticks_msec()
	for k in range(from, to):
		var seed := seed_base + k
		cfg.log_events = true
		var res := MatchRunner.run(cfg, seed, Cli.git_sha())
		# A batch that writes nothing until it finishes is opaque for hours. One
		# small file per worker per match is enough to answer "how long left".
		_write_json("%s/progress_%d.json" % [out, index], {
			"index": index, "done": k - from + 1, "total": to - from,
			"elapsed_s": float(Time.get_ticks_msec() - t_start) / 1000.0,
		})
		var row := {"seed": seed, "score": [res.score.x, res.score.y], "ticks": res.ticks}
		for id in res.metrics.keys():
			row[id] = res.metrics[id]
		rows.append(row)
		if keep_logs:
			res.log.write_jsonl("%s/logs/match_%d.jsonl" % [out, seed])
	_write_json("%s/rows_%d.json" % [out, index], {"rows": rows})

# --- parent ------------------------------------------------------------------

func _run_parent(args: Dictionary) -> void:
	var tier := Cli.s(args, "tier", "smoke")
	var matches := Cli.i(args, "matches", int(TIERS.get(tier, 30)))
	var seed_base := Cli.i(args, "seed-base", 1000)
	var out := Cli.s(args, "out", "runs/%s-%d" % [tier, seed_base])
	var cpus := Cli.effective_cpus()
	var workers := Cli.i(args, "workers", cpus)
	if workers > cpus:
		print("note: %d workers requested but only %d CPUs are available to this process;\n"
			+ "      oversubscribing costs CPU time per match, it does not buy throughput." % [workers, cpus])
	workers = mini(workers, matches)
	var cfg_path := Cli.s(args, "config")
	var cfg := Cli.load_config(args)

	if DirAccess.dir_exists_absolute(ProjectSettings.globalize_path("res://" + out)) and not Cli.b(args, "force"):
		push_error("run directory already exists (runs are immutable): %s" % out)
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://" + out))

	var t0 := Time.get_ticks_msec()
	var pids: Array[int] = []
	var per := int(ceil(float(matches) / float(workers)))
	for w in range(workers):
		var from := w * per
		var to := mini(matches, from + per)
		if from >= to:
			continue
		var argv := PackedStringArray([
			"--headless", "--path", ProjectSettings.globalize_path("res://"),
			"--script", "tools/batch_runner.gd", "--",
			"--worker", "--seed-base", str(seed_base), "--from", str(from), "--to", str(to),
			"--out", out, "--index", str(w)])
		if not cfg_path.is_empty():
			argv.append_array(PackedStringArray(["--config", cfg_path]))
		if args.has("ticks"):
			argv.append_array(PackedStringArray(["--ticks", str(Cli.i(args, "ticks"))]))
		if args.has("set"):
			argv.append_array(PackedStringArray(["--set", Cli.s(args, "set")]))
		if Cli.b(args, "keep-logs"):
			argv.append("--keep-logs")
		if Cli.b(args, "all-stub"):
			argv.append("--all-stub")
		var pid := OS.create_process(OS.get_executable_path(), argv)
		if pid <= 0:
			push_error("failed to spawn worker %d" % w)
		else:
			pids.append(pid)
	print("batch: tier=%s matches=%d workers=%d (of %d available CPUs) out=%s" % [
		tier, matches, pids.size(), cpus, out])
	_wait_for(pids, out, matches)

	var rows := _collect_rows(out)
	var agg := Metrics.aggregate(rows)
	var wall := Time.get_ticks_msec() - t0
	var manifest := {
		"tier": tier,
		"matches": rows.size(),
		"requested": matches,
		"seed_base": seed_base,
		"config": cfg.config_name,
		"config_hash": cfg.content_hash(),
		# 6.4.3: a run whose manifest does not name its value grid is not a
		# reference — two runs fitted against different grids are not comparable,
		# and nothing else in the system would notice.
		"xt_table": cfg.s("ai.xt_table"),
		"pinning": cfg.pinning.describe(),
		"git_sha": Cli.git_sha(),
		"wall_ms": wall,
		"workers": pids.size(),
	}
	_write_json("%s/manifest.json" % out, manifest)
	_write_json("%s/summary.json" % out, {"manifest": manifest, "aggregate": agg})
	_print_summary(tier, rows.size(), agg, wall)

	if args.has("compare"):
		var other := Cli.s(args, "compare")
		var cmp := Comparison.compare_runs(other, out)
		_write_json("%s/comparison.json" % out, cmp)
		print(Comparison.render_text(cmp))

func _wait_for(pids: Array[int], out: String, matches: int) -> void:
	var last_report := 0
	while true:
		var alive := 0
		for pid in pids:
			if OS.is_process_running(pid):
				alive += 1
		if alive == 0:
			return
		var now := Time.get_ticks_msec()
		if now - last_report > 30000:
			last_report = now
			var done := _progress(out)
			var rate := float(done) / maxf(float(now) / 60000.0, 0.001)
			print("  %d/%d matches  (%.1f/min, ~%.0f min left, %d workers alive)" % [
				done, matches, rate, (float(matches - done) / maxf(rate, 0.01)), alive])
		OS.delay_msec(500)

func _progress(out: String) -> int:
	var done := 0
	var dir := DirAccess.open(ProjectSettings.globalize_path("res://" + out))
	if dir == null:
		return 0
	for f in dir.get_files():
		if not f.begins_with("progress_"):
			continue
		var v: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://%s/%s" % [out, f]))
		if typeof(v) == TYPE_DICTIONARY:
			done += int(v["done"])
	return done

func _collect_rows(out: String) -> Array:
	var rows: Array = []
	var dir := DirAccess.open(ProjectSettings.globalize_path("res://" + out))
	if dir == null:
		return rows
	for f in dir.get_files():
		if not f.begins_with("rows_"):
			continue
		var txt := FileAccess.get_file_as_string("res://%s/%s" % [out, f])
		var v: Variant = JSON.parse_string(txt)
		if typeof(v) == TYPE_DICTIONARY:
			rows.append_array(v["rows"])
	rows.sort_custom(func(a, b): return int(a["seed"]) < int(b["seed"]))
	return rows

func _print_summary(tier: String, n: int, agg: Dictionary, wall: int) -> void:
	print("--- %s batch: %d matches in %.1f s ---" % [tier, n, float(wall) / 1000.0])
	print("%-26s %8s %8s %8s  %-12s %s" % ["metric", "mean", "sd", "ci95", "band", "status"])
	for m in Metrics.registry():
		if not agg.has(m.id):
			continue
		var a: Dictionary = agg[m.id]
		var half := 1.96 * float(a["se"])
		var status := Metrics.band_status(m.id, float(a["mean"]), half)
		print("%-26s %8.3f %8.3f %8.3f  [%5.2f,%5.2f] %s%s" % [
			m.id, a["mean"], a["sd"], half, m.band.x, m.band.y, status,
			"" if m.reference_valid else "  (not a valid stub reference)"])

func _write_json(path: String, data: Dictionary) -> void:
	var full := "res://" + path if not path.begins_with("res://") else path
	var dir := full.get_base_dir()
	if not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(dir)):
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	var f := FileAccess.open(full, FileAccess.WRITE)
	if f == null:
		push_error("cannot write %s" % full)
		return
	f.store_string(JSON.stringify(data, "  "))
	f.close()
