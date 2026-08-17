class_name ReplayPlayer
extends RefCounted

## Playback = re-running the sim from (seed, config). The recorded snapshots are
## only for scrubbing; the authority is always the re-run.

var ctx: SimContext
var cfg: SimConfig
var seed: int = 0

static func open(cfg_: SimConfig, seed_: int) -> ReplayPlayer:
	var rp := ReplayPlayer.new()
	rp.cfg = cfg_
	rp.seed = seed_
	rp.restart()
	return rp

func restart() -> void:
	ctx = SimContext.make(cfg, seed, "")
	TeamSetup.build(ctx)
	ctx.referee.reset(ctx)
	ctx.world.half = 1
	ctx.mset.restart.setup(ctx, RestartState.Kind.KICKOFF, 0, Pitch.CENTRE, "kickoff")

func step() -> void:
	if ctx.referee.match_over:
		return
	TickDriver.step(ctx)

## Advance to an exact tick, re-running from kickoff if we are already past it.
func seek(tick: int) -> void:
	if ctx.world.tick > tick:
		restart()
	while ctx.world.tick < tick and not ctx.referee.match_over:
		TickDriver.step(ctx)

func world() -> WorldState:
	return ctx.world
