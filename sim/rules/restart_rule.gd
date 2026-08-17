class_name RestartRule
extends RefCounted

## Interface for restart handling. The crude implementation (2.7) is the
## anti-deadlock safety net that every batch run depends on; the real one (5.6) is
## the choreography. Both share the geometry in RestartGeometry so they cannot
## disagree about the laws.

## Hard cap on any restart: past this the referee forces play to resume, so a
## match can never deadlock.
const HARD_CAP_TICKS := 900

func setup(ctx: SimContext, kind: int, team: int, pos: Vector3, reason: String) -> void:
	_begin(ctx, kind, team, pos, reason, false)

func update(_ctx: SimContext) -> void:
	pass

# --- shared implementation ---------------------------------------------------

func _begin(ctx: SimContext, kind: int, team: int, pos: Vector3, reason: String, role_aware: bool) -> void:
	var s := ctx.world
	var place := RestartGeometry.placement(kind, team, pos)
	s.play_state = WorldState.Play.RESTART_SETUP
	var r := s.restart
	r.kind = kind
	r.team = team
	r.pos = place
	r.setup_ticks = RestartGeometry.setup_ticks(ctx.cfg, kind)
	r.opponent_distance = RestartGeometry.opponent_distance(kind)
	r.started_tick = s.tick
	r.awarded_for = reason
	r.ball_placed = true
	r.taker = RestartGeometry.choose_taker(ctx, kind, team, place, role_aware)
	BallPhysics.place_for_restart(s, place, ctx.cfg)
	ctx.pending_pass = {}
	ctx.pending_shot = {}
	for i in s.active_ids:
		var p: PlayerState = s.players[i]
		p.kick_intent = null
		p.intent = PlayerState.Intent.RESTART_WAIT
		p.touch_lockout = 0
	if kind == RestartState.Kind.KICKOFF:
		_place_for_kickoff(ctx, team)
	ctx.emit(EventTypes.RESTART, r.taker, team, place,
		{"kind": r.kind_name(), "reason": reason, "setup_ticks": r.setup_ticks})

## Both teams reform in their own halves. Instant rather than a 30-second walk
## back: dead-time compression is 9.3's business and this is where it applies.
func _place_for_kickoff(ctx: SimContext, taking_team: int) -> void:
	var s := ctx.world
	for i in s.active_ids:
		var p: PlayerState = s.players[i]
		var idx := i if p.team == 0 else i - 11
		p.pos = Formation.kickoff_position(p.team, idx, p.team == taking_team)
		p.vel = Vector3.ZERO
		p.facing = 0.0 if p.team == 0 else PI
		p.jump_t = 0.0
		p.head_height = 0.0

## Common per-tick movement while a restart is being set up.
func _drive_players(ctx: SimContext, walk_frac: float, enforce_distance: bool) -> void:
	var s := ctx.world
	var r := s.restart
	for i in s.active_ids:
		var p: PlayerState = s.players[i]
		if i == r.taker:
			var behind := Vector3(r.pos.x - p.pos.x, 0.0, r.pos.z - p.pos.z)
			p.intent = PlayerState.Intent.RESTART_TAKE
			p.move_target = r.pos
			p.move_speed_frac = 1.0 if behind.length() > 3.0 else walk_frac
			if p.kick_intent == null:
				p.kick_intent = RestartGeometry.kick_intent_for(ctx, r.taker, r.kind)
			continue
		p.intent = PlayerState.Intent.RESTART_WAIT
		var idx := i if p.team == 0 else i - 11
		var slot := Formation.slot_for(p.team, idx)
		var off_x := (r.pos.x - Pitch.HALF_LENGTH) * 0.45
		var off_z := (r.pos.z - Pitch.HALF_WIDTH) * 0.30
		var target := Pitch.clamp_to_pitch(Vector3(slot.x + off_x, 0.0, slot.z + off_z), 1.5)
		if enforce_distance and p.team != r.team:
			var away := Vector3(target.x - r.pos.x, 0.0, target.z - r.pos.z)
			if away.length() < r.opponent_distance:
				if away.length() < 0.1:
					away = Vector3(Pitch.attack_dir(p.team), 0.0, 0.3)
				target = r.pos + away.normalized() * (r.opponent_distance + 0.5)
				target = Pitch.clamp_to_pitch(target, 1.0)
		p.move_target = target
		p.move_speed_frac = walk_frac

## Resume test shared by both implementations.
func _try_resume(ctx: SimContext, require_clear: bool) -> void:
	var s := ctx.world
	var r := s.restart
	if r.setup_ticks > 0:
		r.setup_ticks -= 1
	var taker_ok := false
	if r.taker >= 0:
		var t: PlayerState = s.players[r.taker]
		taker_ok = Vector3(t.pos.x - r.pos.x, 0.0, t.pos.z - r.pos.z).length() < 1.1
	var elapsed := s.tick - r.started_tick
	var clear := true
	if require_clear:
		for i in s.active_ids:
			var p: PlayerState = s.players[i]
			if p.team == r.team:
				continue
			if Vector3(p.pos.x - r.pos.x, 0.0, p.pos.z - r.pos.z).length() < r.opponent_distance - 1.0:
				clear = false
				break
	# the ball must not drift off the spot while we wait
	if Vector3(s.ball.pos.x - r.pos.x, 0.0, s.ball.pos.z - r.pos.z).length() > 0.35:
		BallPhysics.place_for_restart(s, r.pos, ctx.cfg)
	# a taker who cannot get there is replaced rather than stalling the match
	if elapsed > 300 and not taker_ok:
		r.taker = RestartGeometry.choose_taker(ctx, r.kind, r.team, r.pos, false)
		var nt: PlayerState = s.players[r.taker]
		nt.kick_intent = RestartGeometry.kick_intent_for(ctx, r.taker, r.kind)
		r.started_tick = s.tick - 200
	if elapsed > HARD_CAP_TICKS:
		clear = true
		taker_ok = true
		r.setup_ticks = 0
	if r.setup_ticks <= 0 and taker_ok and clear:
		_resume(ctx)

func _resume(ctx: SimContext) -> void:
	var s := ctx.world
	var r := s.restart
	s.play_state = WorldState.Play.LIVE
	var t: PlayerState = s.players[r.taker]
	t.intent = PlayerState.Intent.RESTART_TAKE
	if t.kick_intent == null:
		t.kick_intent = RestartGeometry.kick_intent_for(ctx, r.taker, r.kind)
	ctx.emit(EventTypes.RESUME, r.taker, r.team, r.pos,
		{"kind": r.kind_name(), "dead_ticks": s.tick - r.started_tick})
	if r.kind == RestartState.Kind.KICKOFF:
		ctx.emit(EventTypes.KICKOFF, r.taker, r.team, r.pos, {"half": s.half})
	ctx.referee.on_play_resumed(ctx)
	r.kind = RestartState.Kind.NONE
