class_name WorldState
extends RefCounted

## The single mutable struct the whole sim reads and writes (L2 1.1).
## No Nodes, no signals, no scene references.

enum Play { LIVE, DEAD, RESTART_SETUP }

const PLAYER_COUNT := 22
const SNAPSHOT_VERSION := 2

var tick: int = 0
var ball: BallState = BallState.new()
var players: Array[PlayerState] = []      # INVARIANT 5: always length 22
var play_state: int = Play.DEAD
var restart: RestartState = RestartState.new()
var score: Vector2i = Vector2i.ZERO
var half: int = 1
var half_start_tick: int = 0
var stoppage_ticks: int = 0
var active_ids: PackedInt32Array = PackedInt32Array()

func _init() -> void:
	players.resize(PLAYER_COUNT)
	for i in range(PLAYER_COUNT):
		var p := PlayerState.new()
		p.id = i
		p.team = 0 if i < 11 else 1
		p.is_gk = (i == 0 or i == 11)
		p.role = PlayerState.Role.GK if p.is_gk else PlayerState.Role.MID
		players[i] = p
	rebuild_active()

## Rebuilt only when activity changes; all iteration goes through it.
func rebuild_active() -> void:
	var ids := PackedInt32Array()
	for i in range(PLAYER_COUNT):
		if players[i].active and not players[i].sent_off:
			ids.append(i)
	active_ids = ids

func player(i: int) -> PlayerState:
	return players[i]

func active_of_team(team: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	for i in active_ids:
		if players[i].team == team:
			out.append(i)
	return out

func goalkeeper_of(team: int) -> int:
	var gk := 0 if team == 0 else 11
	if players[gk].active and not players[gk].sent_off:
		return gk
	for i in active_ids:
		if players[i].team == team and players[i].is_gk:
			return i
	return -1

func team_count(team: int) -> int:
	var n := 0
	for i in active_ids:
		if players[i].team == team:
			n += 1
	return n

## Game clock is display only (INVARIANT 4): ticks x 7.5 / 60.
func display_seconds() -> float:
	return float(tick) * 7.5 / 60.0

# --- serialisation -----------------------------------------------------------
# Hand-rolled buffer: compact and stable across engine versions. Attribute blocks
# are static within a match and are deliberately not serialised.

func snapshot() -> PackedByteArray:
	var b := StreamPeerBuffer.new()
	b.put_32(SNAPSHOT_VERSION)
	b.put_32(tick)
	b.put_32(play_state)
	b.put_32(half)
	b.put_32(half_start_tick)
	b.put_32(stoppage_ticks)
	b.put_32(score.x)
	b.put_32(score.y)
	_put_vec(b, ball.pos)
	_put_vec(b, ball.vel)
	_put_vec(b, ball.spin)
	b.put_32(ball.last_toucher)
	b.put_32(ball.last_touch_tick)
	b.put_32(ball.last_deliberate_toucher)
	b.put_32(ball.last_deliberate_tick)
	b.put_8(1 if ball.rolling else 0)
	b.put_32(restart.kind)
	b.put_32(restart.team)
	_put_vec(b, restart.pos)
	b.put_32(restart.taker)
	b.put_32(restart.setup_ticks)
	b.put_8(1 if restart.ball_placed else 0)
	b.put_float(restart.opponent_distance)
	b.put_32(restart.started_tick)
	for i in range(PLAYER_COUNT):
		var p: PlayerState = players[i]
		b.put_8(1 if p.active else 0)
		b.put_8(1 if p.sent_off else 0)
		b.put_8(p.yellow_cards)
		b.put_8(p.role)
		_put_vec(b, p.pos)
		_put_vec(b, p.vel)
		b.put_float(p.facing)
		b.put_float(p.stride_phase)
		b.put_float(p.stride_adjust)
		b.put_32(p.intent)
		_put_vec(b, p.move_target)
		b.put_float(p.move_speed_frac)
		b.put_8(1 if p.arrive else 0)
		b.put_32(p.intent_tick)
		b.put_32(p.commit_target)
		b.put_32(p.pursue_until)
		b.put_32(p.last_touch_tick)
		b.put_32(p.touch_lockout)
		b.put_32(p.challenge_cooldown)
		b.put_float(p.reach_bonus)
		b.put_float(p.jump_t)
		b.put_float(p.jump_vy)
		b.put_float(p.head_height)
		# 6.1.2: the advantage rewind (5.5) restores a world mid-play, and a
		# player whose commitment window survived the rewind while its decision
		# did not would re-decide on a tick it should not have.
		b.put_32(p.decision.kind)
		_put_vec(b, p.decision.target)
		b.put_32(p.decision.target_player)
		b.put_float(p.decision.score)
		b.put_float(p.decision.runner_up)
		b.put_32(p.decision.decided_tick)
		b.put_32(p.decision.commit_until)
		b.put_float(p.decision.abort_below)
	return b.data_array

func restore_from(buf: PackedByteArray) -> void:
	var b := StreamPeerBuffer.new()
	b.data_array = buf
	var v := b.get_32()
	assert(v == SNAPSHOT_VERSION)
	tick = b.get_32()
	play_state = b.get_32()
	half = b.get_32()
	half_start_tick = b.get_32()
	stoppage_ticks = b.get_32()
	score = Vector2i(b.get_32(), b.get_32())
	var bp := _get_vec(b)
	var bv := _get_vec(b)
	var bs := _get_vec(b)
	BallPhysics.restore(ball, bp, bv, bs)
	ball.last_toucher = b.get_32()
	ball.last_touch_tick = b.get_32()
	ball.last_deliberate_toucher = b.get_32()
	ball.last_deliberate_tick = b.get_32()
	ball.rolling = b.get_8() == 1
	restart.kind = b.get_32()
	restart.team = b.get_32()
	restart.pos = _get_vec(b)
	restart.taker = b.get_32()
	restart.setup_ticks = b.get_32()
	restart.ball_placed = b.get_8() == 1
	restart.opponent_distance = b.get_float()
	restart.started_tick = b.get_32()
	for i in range(PLAYER_COUNT):
		var p: PlayerState = players[i]
		p.active = b.get_8() == 1
		p.sent_off = b.get_8() == 1
		p.yellow_cards = b.get_8()
		p.role = b.get_8()
		p.pos = _get_vec(b)
		p.vel = _get_vec(b)
		p.facing = b.get_float()
		p.stride_phase = b.get_float()
		p.stride_adjust = b.get_float()
		p.intent = b.get_32()
		p.move_target = _get_vec(b)
		p.move_speed_frac = b.get_float()
		p.arrive = b.get_8() == 1
		p.intent_tick = b.get_32()
		p.commit_target = b.get_32()
		p.pursue_until = b.get_32()
		p.last_touch_tick = b.get_32()
		p.touch_lockout = b.get_32()
		p.challenge_cooldown = b.get_32()
		p.reach_bonus = b.get_float()
		p.jump_t = b.get_float()
		p.jump_vy = b.get_float()
		p.head_height = b.get_float()
		p.decision.kind = b.get_32()
		p.decision.target = _get_vec(b)
		p.decision.target_player = b.get_32()
		p.decision.score = b.get_float()
		p.decision.runner_up = b.get_float()
		p.decision.decided_tick = b.get_32()
		p.decision.commit_until = b.get_32()
		p.decision.abort_below = b.get_float()
		p.kick_intent = null
	rebuild_active()

static func from_snapshot(buf: PackedByteArray) -> WorldState:
	var s := WorldState.new()
	s.restore_from(buf)
	return s

func state_hash() -> int:
	return hash(snapshot())

func _put_vec(b: StreamPeerBuffer, v: Vector3) -> void:
	b.put_float(v.x)
	b.put_float(v.y)
	b.put_float(v.z)

func _get_vec(b: StreamPeerBuffer) -> Vector3:
	var x := b.get_float()
	var y := b.get_float()
	var z := b.get_float()
	return Vector3(x, y, z)
