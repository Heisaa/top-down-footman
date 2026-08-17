class_name RestartReal
extends RestartRule

## L2 5.6. Each dead-ball type: taker selection, ball placement, minimum opponent
## distances, wall formation, and the resume condition. Written at REALISTIC
## timings and compressed by restart.urgency (9.3) — never written pre-compressed.

func setup(ctx: SimContext, kind: int, team: int, pos: Vector3, reason: String) -> void:
	_begin(ctx, kind, team, pos, reason, true)

func update(ctx: SimContext) -> void:
	var s := ctx.world
	var r := s.restart
	# taker walks to the ball; everyone else jogs into shape
	_drive_players(ctx, 0.55, true)
	match r.kind:
		RestartState.Kind.PENALTY:
			_shape_penalty(ctx)
		RestartState.Kind.FREE_KICK:
			_shape_wall(ctx)
		RestartState.Kind.CORNER:
			_shape_corner(ctx)
		_:
			pass
	_try_resume(ctx, true)

## A wall at the mandated distance, on the line between the ball and the goal.
func _shape_wall(ctx: SimContext) -> void:
	var s := ctx.world
	var r := s.restart
	var defending := 1 - r.team
	var goal := Pitch.goal_mouth_centre(defending)
	var dist := Vector3(goal.x - r.pos.x, 0.0, goal.z - r.pos.z).length()
	if dist > 32.0:
		return
	var dir := Vector3(goal.x - r.pos.x, 0.0, goal.z - r.pos.z).normalized()
	var lateral := Vector3(-dir.z, 0.0, dir.x)
	var wall_centre := r.pos + dir * r.opponent_distance
	var picked := _nearest_defenders(ctx, defending, wall_centre, 3)
	var n := picked.size()
	for k in range(n):
		var p: PlayerState = s.players[picked[k]]
		var offset := (float(k) - float(n - 1) * 0.5) * 0.65
		p.move_target = Pitch.clamp_to_pitch(wall_centre + lateral * offset, 0.5)
		p.move_speed_frac = 1.0
	var gk := s.goalkeeper_of(defending)
	if gk >= 0:
		var g: PlayerState = s.players[gk]
		g.move_target = goal + Vector3(Pitch.attack_dir(defending), 0.0, 0.0) * 1.2 \
			+ Vector3(0.0, 0.0, signf(r.pos.z - Pitch.HALF_WIDTH) * 1.5)
		g.move_speed_frac = 0.8

## Everyone out of the area and behind the ball; the keeper on their line.
func _shape_penalty(ctx: SimContext) -> void:
	var s := ctx.world
	var r := s.restart
	var defending := 1 - r.team
	var goal := Pitch.goal_mouth_centre(defending)
	var out_dir := -Pitch.attack_dir(r.team)
	for i in s.active_ids:
		var p: PlayerState = s.players[i]
		if i == r.taker:
			continue
		if p.is_gk and p.team == defending:
			p.move_target = Vector3(goal.x + Pitch.attack_dir(defending) * 0.3, 0.0, goal.z)
			p.move_speed_frac = 0.6
			continue
		var edge_x := r.pos.x + out_dir * 8.0
		p.move_target = Pitch.clamp_to_pitch(Vector3(edge_x, 0.0,
			clampf(p.pos.z, 6.0, Pitch.WIDTH - 6.0)), 1.0)
		p.move_speed_frac = 0.7

## Attackers gather at the far post, defenders mark the six-yard box.
func _shape_corner(ctx: SimContext) -> void:
	var s := ctx.world
	var r := s.restart
	var defending := 1 - r.team
	var goal := Pitch.goal_mouth_centre(defending)
	var into := Pitch.attack_dir(r.team)
	var k := 0
	for i in s.active_ids:
		var p: PlayerState = s.players[i]
		if i == r.taker or p.is_gk:
			continue
		var lane := float(k % 5) - 2.0
		k += 1
		var depth := 5.0 + float(k % 3) * 2.0
		var base := Vector3(goal.x - into * depth, 0.0, Pitch.HALF_WIDTH + lane * 2.2)
		if p.team == defending:
			base += Vector3(into * 1.2, 0.0, 0.0)
		p.move_target = Pitch.clamp_to_pitch(base, 0.8)
		p.move_speed_frac = 0.85

func _nearest_defenders(ctx: SimContext, team: int, to: Vector3, count: int) -> PackedInt32Array:
	var s := ctx.world
	var ids: Array[int] = []
	for i in s.active_ids:
		var p: PlayerState = s.players[i]
		if p.team != team or p.is_gk:
			continue
		ids.append(i)
	ids.sort_custom(func(a, b):
		var da := Vector3(s.players[a].pos.x - to.x, 0.0, s.players[a].pos.z - to.z).length()
		var db := Vector3(s.players[b].pos.x - to.x, 0.0, s.players[b].pos.z - to.z).length()
		if absf(da - db) < 1e-6:
			return a < b
		return da < db)
	var out := PackedInt32Array()
	for i in range(mini(count, ids.size())):
		out.append(ids[i])
	return out
