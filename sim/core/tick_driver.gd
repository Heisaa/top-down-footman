class_name TickDriver
extends RefCounted

## L2 1.2. Three rates, all derived from one base tick, all advanced by an explicit
## loop that never reads engine delta (INVARIANT 2/4):
##   240 Hz ball sub-step, 60 Hz base tick, 10 Hz decisions staggered by id % 6.
##
## In-editor this is called from a driver Node's _physics_process; headless it is
## called in a tight while loop. Same function, different caller.

static func step(ctx: SimContext) -> void:
	var s := ctx.world
	ctx.clear_tick_scratch()

	# per-tick derived data, computed once and read many times (1.10 lever 6)
	Pressure.rebuild(s, ctx.cfg)
	Reach.rebuild_envelopes(s, ctx.cfg)
	BallPath.rebuild(ctx)

	for team in [0, 1]:
		var gk := s.goalkeeper_of(team)
		if gk >= 0:
			ctx.mset.gk_hands.pre_tick(ctx, gk)

	if s.play_state == WorldState.Play.LIVE:
		Decisions.update(ctx)
	else:
		ctx.mset.restart.update(ctx)

	Locomotion.step_all(ctx)
	Contests.update(ctx)
	BallPhysics.step_tick(ctx)
	ctx.referee.tick(ctx)

	s.tick += 1
	ctx.ticks_run += 1

## Runs a whole match. Kickoff -> half -> half-time -> half -> full time.
static func run_match(ctx: SimContext) -> void:
	var limit := ctx.cfg.match_ticks + 20000    # hard bound; the referee ends it
	while not ctx.referee.match_over and ctx.world.tick < limit:
		step(ctx)
