class_name OffsideReal
extends OffsideRule

## L2 5.2. Two-stage, because the law is two-stage: at the kick instant capture
## every attacker's position against the second-last defender and the ball; then
## adjudicate later, when a flagged attacker plays it.
##
## Deliberate simplifications, both in the trade register:
##   - "interfering with an opponent" reduces to a proximity test against the keeper
##   - any defender touch clears the snapshot (deflection or deliberate play alike)

var snapshot: OffsideSnapshot = null
var _pass_counter: int = 0

func reset() -> void:
	snapshot = null
	_pass_counter = 0

func on_kick(ctx: SimContext, kicker: int, intent: KickIntent) -> void:
	var s := ctx.world
	var p: PlayerState = s.players[kicker]
	if not ctx.cfg.b("rules.offside_enabled"):
		return
	# a throw-in cannot be offside; set-piece deliveries are captured normally
	if s.restart.kind == RestartState.Kind.THROW_IN:
		snapshot = null
		return
	_pass_counter += 1
	var snap := OffsideSnapshot.new()
	snap.taken_at_tick = s.tick
	snap.pass_id = _pass_counter
	snap.team = p.team
	var dir := Pitch.attack_dir(p.team)
	var second_last := _second_last_defender_x(ctx, 1 - p.team)
	var ball_x := s.ball.pos.x
	var flagged := PackedInt32Array()
	for i in s.active_ids:
		var a: PlayerState = s.players[i]
		if a.team != p.team or i == kicker:
			continue
		# must be in the opponent half
		if (a.pos.x - Pitch.HALF_LENGTH) * dir <= 0.0:
			continue
		if (a.pos.x - ball_x) * dir <= 0.0:
			continue
		if (a.pos.x - second_last) * dir <= 0.0:
			continue
		flagged.append(i)
	snap.offside_players = flagged
	snapshot = snap

func adjudicate(ctx: SimContext, toucher: int) -> void:
	if snapshot == null:
		return
	var s := ctx.world
	var p: PlayerState = s.players[toucher]
	if p.team != snapshot.team:
		# a defender played it: snapshot is spent either way (simplification)
		snapshot = null
		return
	var guilty := snapshot.has(toucher)
	if not guilty:
		guilty = _interfering(ctx, toucher)
	# 5.8: offside is near-perfect, deliberately — a wrongly disallowed goal is the
	# most frustrating outcome for a spectator and there is no VAR narrative here.
	var err: float = ctx.cfg.f("rules.offside_error_rate")
	if err > 0.0 and ctx.rng.chance(RngBank.Stream.REFEREE, err):
		guilty = not guilty
	if not guilty:
		snapshot = null
		return
	ctx.emit(EventTypes.OFFSIDE, toucher, p.team, s.ball.pos,
		{"pass_id": snapshot.pass_id, "flagged_at": snapshot.taken_at_tick})
	ctx.request_dead_ball(RestartState.Kind.FREE_KICK, 1 - p.team, s.ball.pos, "offside")
	snapshot = null

## Proximity-and-line-of-sight against the keeper, standing in for "interfering
## with an opponent".
func _interfering(ctx: SimContext, toucher: int) -> bool:
	var s := ctx.world
	var p: PlayerState = s.players[toucher]
	if snapshot.offside_players.is_empty():
		return false
	var gk := s.goalkeeper_of(1 - p.team)
	if gk < 0:
		return false
	var g: PlayerState = s.players[gk]
	for i in snapshot.offside_players:
		var a: PlayerState = s.players[i]
		if Vector3(a.pos.x - g.pos.x, 0.0, a.pos.z - g.pos.z).length() < 2.5 \
				and Vector3(a.pos.x - s.ball.pos.x, 0.0, a.pos.z - s.ball.pos.z).length() < 6.0:
			return true
	return false

## Second-last defender's x, keeper included, measured along the attacking
## direction of the passing team.
func _second_last_defender_x(ctx: SimContext, defending_team: int) -> float:
	var s := ctx.world
	var dir := Pitch.attack_dir(1 - defending_team)
	var xs: Array[float] = []
	for i in s.active_ids:
		if s.players[i].team == defending_team:
			xs.append(s.players[i].pos.x * dir)
	if xs.size() < 2:
		return Pitch.goal_line_x(defending_team) * dir
	xs.sort()
	# largest along the attack direction is the last defender; take the next one
	var second: float = xs[xs.size() - 2]
	return second * dir
