extends SceneTree

## L2 1.10 — the perf scenario. Records ticks/second and where the time goes, so a
## regression is attributable to a commit rather than noticed months later.
##
## The timing lives HERE, not in sim/: INVARIANT 2 forbids reading Time inside the
## simulation. This runs the same phases in the same order as TickDriver.step.
##
##   godot --headless --script tools/profile.gd -- --ticks 6000 --seed 3

const BUDGET_REALTIME := 150.0   # 720 sim-seconds in <= 4.8 s wall

func _initialize() -> void:
	var args := Cli.parse(OS.get_cmdline_user_args())
	var cfg := Cli.load_config(args)
	var ticks := Cli.i(args, "ticks", 6000)
	var seed := Cli.i(args, "seed", 3)

	var ctx := SimContext.make(cfg, seed, "")
	ctx.log.enabled = not Cli.b(args, "no-log")
	TeamSetup.build(ctx)
	ctx.referee.reset(ctx)
	ctx.world.half = 1
	ctx.mset.restart.setup(ctx, RestartState.Kind.KICKOFF, 0, Pitch.CENTRE, "kickoff")

	var acc := {"pressure": 0, "reach": 0, "ballpath": 0, "gk": 0, "decisions": 0,
		"locomotion": 0, "contests": 0, "ball": 0, "referee": 0}
	var t_start := Time.get_ticks_usec()
	for i in range(ticks):
		var s := ctx.world
		ctx.clear_tick_scratch()
		var t0 := Time.get_ticks_usec()
		Pressure.rebuild(s, cfg)
		var t1 := Time.get_ticks_usec()
		Reach.rebuild_envelopes(s, cfg)
		var t2 := Time.get_ticks_usec()
		BallPath.rebuild(ctx)
		var t3 := Time.get_ticks_usec()
		for team in [0, 1]:
			var gk := s.goalkeeper_of(team)
			if gk >= 0:
				ctx.mset.gk_hands.pre_tick(ctx, gk)
		var t4 := Time.get_ticks_usec()
		if s.play_state == WorldState.Play.LIVE:
			Decisions.update(ctx)
		else:
			ctx.mset.restart.update(ctx)
		var t5 := Time.get_ticks_usec()
		Locomotion.step_all(ctx)
		var t6 := Time.get_ticks_usec()
		Contests.update(ctx)
		var t7 := Time.get_ticks_usec()
		BallPhysics.step_tick(ctx)
		var t8 := Time.get_ticks_usec()
		ctx.referee.tick(ctx)
		var t9 := Time.get_ticks_usec()
		s.tick += 1
		acc["pressure"] += t1 - t0
		acc["reach"] += t2 - t1
		acc["ballpath"] += t3 - t2
		acc["gk"] += t4 - t3
		acc["decisions"] += t5 - t4
		acc["locomotion"] += t6 - t5
		acc["contests"] += t7 - t6
		acc["ball"] += t8 - t7
		acc["referee"] += t9 - t8
		if ctx.referee.match_over:
			ticks = i + 1
			break
	var total := Time.get_ticks_usec() - t_start

	var per_tick := float(total) / float(ticks)
	var realtime := (float(ticks) / 60.0) / (float(total) / 1e6)
	print("perf: %d ticks in %.2f s = %.1f us/tick = %.1fx realtime (budget %.0fx, 111 us/tick)" % [
		ticks, float(total) / 1e6, per_tick, realtime, BUDGET_REALTIME])
	var keys: Array = acc.keys()
	keys.sort_custom(func(a, b): return int(acc[a]) > int(acc[b]))
	for k in keys:
		print("  %-11s %8.1f us/tick  %5.1f%%" % [
			k, float(acc[k]) / float(ticks), 100.0 * float(acc[k]) / float(total)])
	if realtime < BUDGET_REALTIME:
		print("BUDGET MISSED by %.1fx — see 1.10 for the lever list" % (BUDGET_REALTIME / realtime))
	quit(0)
