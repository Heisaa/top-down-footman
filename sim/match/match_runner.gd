class_name MatchRunner
extends RefCounted

## L2 2.8. Kickoff -> half -> half-time -> half -> full time. The game clock is a
## x7.5 display value derived from tick and is never read by sim code
## (INVARIANT 4).

static func run(cfg: SimConfig, seed: int, git_sha: String = "", record: Recorder = null) -> MatchResult:
	var ctx := SimContext.make(cfg, seed, git_sha)
	TeamSetup.build(ctx)
	ctx.referee.reset(ctx)
	ctx.world.half = 1
	ctx.world.half_start_tick = 0
	ctx.mset.restart.setup(ctx, RestartState.Kind.KICKOFF, 0, Pitch.CENTRE, "kickoff")

	var limit := cfg.match_ticks + 20000
	while not ctx.referee.match_over and ctx.world.tick < limit:
		TickDriver.step(ctx)
		if record != null:
			record.maybe_snapshot(ctx)

	var res := MatchResult.new()
	res.seed = seed
	res.config_hash = cfg.content_hash()
	res.config_name = cfg.config_name
	res.pinning = cfg.pinning.describe()
	res.score = ctx.world.score
	res.ticks = ctx.world.tick
	res.watchdog_firings = ctx.watchdog_firings
	res.players_within_15m = ctx.crowd_sum / float(maxi(ctx.crowd_ticks, 1))
	res.crowded_tick_share = float(ctx.crowd_peak_ticks) / float(maxi(ctx.crowd_ticks, 1))
	res.log = ctx.log
	res.metrics = Metrics.compute_all(ctx.log, res)
	return res
