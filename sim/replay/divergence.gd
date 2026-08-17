class_name Divergence
extends RefCounted

## L2 1.5. The tool that answers "what did my change actually do?" — run the same
## seed before and after and get the exact tick and field where the two worlds
## first differ.

class DivergenceReport extends RefCounted:
	var diverged: bool = false
	var tick: int = -1
	var field: String = ""
	var a_value: String = ""
	var b_value: String = ""
	var ticks_compared: int = 0

	func describe() -> String:
		if not diverged:
			return "identical over %d ticks" % ticks_compared
		return "diverged at tick %d: %s  a=%s  b=%s" % [tick, field, a_value, b_value]

static func compare(a: SimConfig, b: SimConfig, seed: int, max_ticks: int = 0) -> DivergenceReport:
	var rep := DivergenceReport.new()
	var ca := _start(a, seed)
	var cb := _start(b, seed)
	var limit := max_ticks if max_ticks > 0 else a.match_ticks + 20000
	while ca.world.tick < limit:
		if ca.referee.match_over or cb.referee.match_over:
			break
		TickDriver.step(ca)
		TickDriver.step(cb)
		rep.ticks_compared += 1
		if ca.world.snapshot() != cb.world.snapshot():
			rep.diverged = true
			rep.tick = ca.world.tick
			var f := _first_differing_field(ca.world, cb.world)
			rep.field = f[0]
			rep.a_value = f[1]
			rep.b_value = f[2]
			return rep
	return rep

static func _start(cfg: SimConfig, seed: int) -> SimContext:
	var ctx := SimContext.make(cfg, seed, "")
	TeamSetup.build(ctx)
	ctx.referee.reset(ctx)
	ctx.world.half = 1
	ctx.mset.restart.setup(ctx, RestartState.Kind.KICKOFF, 0, Pitch.CENTRE, "kickoff")
	return ctx

static func _first_differing_field(a: WorldState, b: WorldState) -> Array:
	if a.play_state != b.play_state:
		return ["play_state", str(a.play_state), str(b.play_state)]
	if a.score != b.score:
		return ["score", str(a.score), str(b.score)]
	if a.ball.pos != b.ball.pos:
		return ["ball.pos", str(a.ball.pos), str(b.ball.pos)]
	if a.ball.vel != b.ball.vel:
		return ["ball.vel", str(a.ball.vel), str(b.ball.vel)]
	if a.ball.spin != b.ball.spin:
		return ["ball.spin", str(a.ball.spin), str(b.ball.spin)]
	if a.ball.last_toucher != b.ball.last_toucher:
		return ["ball.last_toucher", str(a.ball.last_toucher), str(b.ball.last_toucher)]
	for i in range(WorldState.PLAYER_COUNT):
		var pa: PlayerState = a.players[i]
		var pb: PlayerState = b.players[i]
		if pa.pos != pb.pos:
			return ["players[%d].pos" % i, str(pa.pos), str(pb.pos)]
		if pa.vel != pb.vel:
			return ["players[%d].vel" % i, str(pa.vel), str(pb.vel)]
		if pa.intent != pb.intent:
			return ["players[%d].intent" % i, str(pa.intent), str(pb.intent)]
		if pa.stride_phase != pb.stride_phase:
			return ["players[%d].stride_phase" % i, str(pa.stride_phase), str(pb.stride_phase)]
	return ["<unknown>", "", ""]
