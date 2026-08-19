class_name Threat
extends RefCounted

## L3 6.6.2 / 6.7.3 — what the team on the ball can currently do, as one number
## per player, rebuilt on a fixed tick phase.
##
##   threat[o] = P(the carrier's pass to o arrives) * xt(o's cell)
##
## Both sides read the same list. The attacking side uses it to see which options
## already exist (so a ninth identical support run scores nothing); the defending
## side uses it to know which lanes are worth covering, which is 6.7.3's "cover
## shadow positions cutting the carrier's best options, informed by the same 6.4
## values the carrier is using".
##
## It is computed ONCE per decision period rather than per candidate. Per
## candidate would be ~4.7M belief lookups a match against a 2 s budget for the
## whole of off-ball (6.10.2); this is ~144k, and the pass from the carrier to a
## team-mate does not depend on where a defender is thinking of standing.
##
## Determinism: rebuilt on `tick % DECISION_PERIOD == 0`, before any player
## decides, never opportunistically (6.1.3).

static func rebuild(ctx: SimContext) -> void:
	var s := ctx.world
	var out := ctx.threat
	if out.size() != WorldState.PLAYER_COUNT:
		out.resize(WorldState.PLAYER_COUNT)
		ctx.threat = out
	for i in range(WorldState.PLAYER_COUNT):
		out[i] = 0.0
	ctx.threat_carrier = -1

	var carrier := s.ball.last_deliberate_toucher
	if carrier < 0 or not s.players[carrier].active:
		return
	var c: PlayerState = s.players[carrier]
	ctx.threat_carrier = carrier
	var skill := c.attr(Attributes.A.SHORT_PASSING)
	var face := c.facing_vec()
	for i in s.active_ids:
		if i == carrier:
			continue
		var o: PlayerState = s.players[i]
		if o.team != c.team or o.is_gk:
			continue
		var to := Vector3(o.pos.x - c.pos.x, 0.0, o.pos.z - c.pos.z)
		var d := to.length()
		if d < 0.5:
			continue
		var ang := rad_to_deg(acos(clampf((to.x * face.x + to.z * face.z) / d, -1.0, 1.0)))
		var press := Pressure.at(o.pos, o.team, s, ctx.cfg)
		out[i] = Belief.pass_success(d, ang, press, skill) * Value.xt(ctx, o.pos, o.team)
	ctx.threat = out
