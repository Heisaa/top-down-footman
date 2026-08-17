extends SceneTree

## Run a single match and print its summary. The smallest useful entry point.
##
##   godot --headless --script tools/run_match.gd -- --seed 7 --config configs/baseline.json

func _initialize() -> void:
	var args := Cli.parse(OS.get_cmdline_user_args())
	var cfg := Cli.load_config(args)
	var seed := Cli.i(args, "seed", cfg.seed)
	var t0 := Time.get_ticks_msec()
	var rec: Recorder = null
	if args.has("replay-out"):
		rec = Recorder.make(cfg, seed, Cli.git_sha())
	var res := MatchRunner.run(cfg, seed, Cli.git_sha(), rec)
	var ms := Time.get_ticks_msec() - t0
	print(res.summary())
	print("pinning: %s" % res.pinning)
	print("wall: %d ms  (%.1fx realtime)" % [ms, (float(res.ticks) / 60.0) / maxf(float(ms) / 1000.0, 0.001)])
	var keys: Array = res.metrics.keys()
	keys.sort()
	for k in keys:
		print("  %-26s %8.3f" % [k, res.metrics[k]])
	if args.has("out"):
		res.log.write_jsonl(Cli.s(args, "out"))
	if rec != null:
		rec.save(Cli.s(args, "replay-out"))
	quit(0)
