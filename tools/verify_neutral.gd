extends SceneTree

## The cheapest possible neutrality check (INVARIANT 10).
##
##   godot --headless --script tools/verify_neutral.gd -- --run runs/reference-item5 --matches 6
##
## A change that claims to be bit-identical — a cache, a hoisted constant, an
## early rejection that provably cannot change an answer — should reproduce a
## stored run's metrics EXACTLY on the same seeds. That is a stronger statement
## than "no preserved metric moved beyond its confidence interval", and it costs a
## handful of matches instead of a 500-match paired batch.
##
## If any metric differs at all, the change is not bit-identical, and the full
## paired gate comparison (tools/report.gd) is the test that applies instead.

func _initialize() -> void:
	var args := Cli.parse(OS.get_cmdline_user_args())
	var run_dir := Cli.s(args, "run", "runs/reference-item5")
	var want := Cli.i(args, "matches", 6)
	var rows := Comparison.load_rows(run_dir)
	if rows.is_empty():
		print("no rows in %s" % run_dir)
		quit(1)
		return
	var manifest := Comparison.load_manifest(run_dir)
	var cfg := SimConfig.load_file("res://configs/%s.json" % String(manifest.get("config", "baseline")))
	print("re-running %d of %d matches from %s (config %s, recorded sha %s)" % [
		mini(want, rows.size()), rows.size(), run_dir,
		manifest.get("config", "?"), manifest.get("git_sha", "?")])
	if String(cfg.content_hash()) != String(manifest.get("config_hash", "")):
		# parenthesised: % binds tighter than +, so without these the format applied
		# to the second line only and the first printed its own placeholders
		print(("WARNING: config hash differs from the stored run (%s vs %s) — a tunable has\n"
			+ "         changed since, so any difference below is expected, not a regression.") % [
			cfg.content_hash(), manifest.get("config_hash", "")])

	var identical := 0
	var differing := 0
	var diffs: Dictionary = {}
	for i in range(mini(want, rows.size())):
		var stored: Dictionary = rows[i]
		var seed := int(stored["seed"])
		var res := MatchRunner.run(cfg, seed, Cli.git_sha())
		var row_diff := PackedStringArray()
		if int(res.ticks) != int(stored["ticks"]):
			row_diff.append("ticks %d -> %d" % [int(stored["ticks"]), res.ticks])
		for m in Metrics.registry():
			if not stored.has(m.id):
				continue
			var was := float(stored[m.id])
			var now := float(res.metrics.get(m.id, 0.0))
			if absf(now - was) > 1e-9:
				row_diff.append("%s %.4f -> %.4f" % [m.id, was, now])
				diffs[m.id] = int(diffs.get(m.id, 0)) + 1
		if row_diff.is_empty():
			identical += 1
			print("  seed %-6d identical (%d-%d, %d ticks)" % [seed, res.score.x, res.score.y, res.ticks])
		else:
			differing += 1
			print("  seed %-6d DIFFERS: %s" % [seed, ", ".join(row_diff)])

	print("")
	if differing == 0:
		print("BIT-IDENTICAL on %d matches — the change is neutral by reproduction," % identical)
		print("not by confidence interval. The stored run remains a valid reference.")
	else:
		print("NOT identical: %d of %d matches differ." % [differing, identical + differing])
		var keys: Array = diffs.keys()
		keys.sort()
		for k in keys:
			print("  %-26s differs in %d matches" % [k, diffs[k]])
		print("Run a paired gate batch and compare with tools/report.gd instead.")
	quit(0 if differing == 0 else 1)
