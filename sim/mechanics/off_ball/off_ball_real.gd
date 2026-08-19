class_name OffBallReal
extends OffBallResolver

## L3 6.6 / 6.7 — off-ball movement as a scored candidate set, not a behaviour
## tree, on both sides of the ball.
##
## Attacking (6.6.2):
##     score = w_recv * p_receive * xt(cell) + w_pull * displacement + w_shape * fit
##
## `w_shape` is item 7's term and is ZERO for the whole of item 6, deliberately:
## that is the honest demonstration of what off-ball scoring alone does, and it is
## the measurement item 7 is judged against. What stops ten players converging on
## the ball in its absence is not a shape term but the channel claims (6.6.5) —
## one player per zone, resolved in ascending id.
##
## Defending (6.7.1) is the same shape with a denial term. L3 says "the same
## candidate set with defensive terms" without saying what those terms are, so
## this is the fill-in, derived from 6.7.3's instruction that cover positions cut
## the carrier's best options "informed by the same 6.4 values the carrier is
## using":
##
##     score = w_deny * SUM over opponents of threat[o] * cover(candidate, o)
##
## where `cover` is 1 when the candidate sits on the lane from the carrier to o or
## on top of o, falling off over `ai.cover_sigma`. Marking and cover-shadowing are
## then the same computation — standing next to your man and standing in the lane
## to him differ only in which term of `cover` dominates — and the three jobs of
## 6.7.1 fall out rather than being switched between.
##
## Determinism: everything read here that another player's decision writes is
## rebuilt by Coordination on a fixed tick phase (6.1.3).

const KIND_HOLD_SHAPE := 0
const KIND_IN_BEHIND := 1
const KIND_CHANNEL := 2
const KIND_CHECK_TO_FEET := 3
const KIND_WIDTH := 4
const KIND_OVERLAP := 5
const KIND_SUPPORT := 6
const KIND_DROP := 7
const KIND_RECEIVE := 8

var _pos: Array[Vector3] = []
var _kind: PackedInt32Array = PackedInt32Array()

func update(ctx: SimContext, pid: int) -> void:
	var s := ctx.world
	var p: PlayerState = s.players[pid]

	# 6.5.1: an off-ball run is held for ai.commit_off_ball ticks. Re-deciding a
	# run every 100 ms is how a player oscillates between two spaces and arrives
	# in neither — the same failure the pursuit window already fixes for chases.
	if p.decision.kind == Decision.Kind.MOVE and s.tick < p.decision.commit_until \
			and _commitment_holds(ctx, p):
		_apply(ctx, p, p.decision.target)
		return

	var attacking := _team_has_it(ctx, p)
	var best := Vector3.ZERO
	var best_score := -INF
	var runner_up := -INF

	_build_candidates(ctx, p, attacking)
	# scale the misjudgement to the size of what is being judged, so it is a
	# relative error rather than an absolute one that swamps small scores
	var sigma_judge := 0.35 * (1.0 - p.attr01(Attributes.A.OFF_BALL)) \
		* maxf(Value.xt(ctx, p.pos, p.team), 0.02)
	for i in range(_pos.size()):
		var c := _pos[i]
		var sc := _score_attacking(ctx, p, c, _kind[i]) if attacking \
			else _score_defending(ctx, p, c, _kind[i])
		# 6.6.5: a zone another player already claimed is not available, so the
		# candidate is dropped rather than penalised — a discount would let two
		# players share a channel whenever the score gap was large enough.
		if attacking and not ctx.claims.is_free(Claims.zone_of(c, p.team), pid):
			continue
		# 6.2.4's idea applied to positioning: the SCORE is the truth and the
		# player gets a corrupted read of it, so a poor off-ball player misjudges
		# which space is worth taking in a football-shaped way rather than by
		# rolling a die on the outcome. Its own stream, so adding a candidate
		# cannot reshuffle every perception draw in the match (INVARIANT 3).
		if sigma_judge > 0.0:
			sc += ctx.rng.gauss(RngBank.Stream.OFF_BALL, 0.0, sigma_judge)
		if sc > best_score:
			runner_up = best_score
			best_score = sc
			best = c
		elif sc > runner_up:
			runner_up = sc

	if best_score == -INF:
		best = _hold_shape(ctx, p)
		best_score = 0.0
	if attacking:
		ctx.claims.claim(Claims.zone_of(best, p.team), pid)

	var d := p.decision
	d.kind = Decision.Kind.MOVE
	d.target = best
	d.target_player = ctx.mark_of[pid] if not attacking else -1
	d.score = best_score
	d.runner_up = runner_up
	d.decided_tick = s.tick
	d.commit_until = s.tick + ctx.cfg.i("ai.commit_off_ball")
	# 6.5.1's abort test: the commitment breaks when the option stops being worth
	# what it was worth when it was taken.
	d.abort_below = best_score * 0.55
	_apply(ctx, p, best)

# --- candidates (6.6.1 / 6.7.1) ----------------------------------------------

func _build_candidates(ctx: SimContext, p: PlayerState, attacking: bool) -> void:
	_pos.clear()
	_kind.clear()
	var s := ctx.world
	var dir := Pitch.attack_dir(p.team)
	var carrier := ctx.threat_carrier
	var cpos := s.players[carrier].pos if carrier >= 0 else s.ball.pos

	_add(_hold_shape(ctx, p), KIND_HOLD_SHAPE)

	if attacking:
		# 6.6.4: a pass already on its way to me wins by a large margin, but it is
		# a CANDIDATE, so a receiver who can see they will not arrive is free to
		# abandon it — which is STATUS gap 1's "receiver meets the ball a metre
		# off-line", scored instead of routed.
		if not ctx.pending_pass.is_empty() and int(ctx.pending_pass.get("receiver", -1)) == p.id:
			_add(Pursuit.chase_point(ctx, p, 2.5), KIND_RECEIVE)
		var line := OffsideRule.second_last_defender_x(s, 1 - p.team)
		_add(Pitch.clamp_to_pitch(Vector3(line + dir * 12.0, 0.0, p.pos.z), 1.0), KIND_IN_BEHIND)
		_add(Pitch.clamp_to_pitch(Vector3(line - dir * 1.0, 0.0, _channel_z(p, 1)), 1.0), KIND_CHANNEL)
		_add(_toward(p.pos, cpos, 6.0), KIND_CHECK_TO_FEET)
		_add(Pitch.clamp_to_pitch(Vector3(p.pos.x, 0.0, _touchline_z(p)), 1.0), KIND_WIDTH)
		_add(Pitch.clamp_to_pitch(Vector3(cpos.x + dir * 9.0, 0.0, _touchline_z(p)), 1.0), KIND_OVERLAP)
		_add(Pitch.clamp_to_pitch(Vector3(cpos.x - dir * 8.0, 0.0, cpos.z), 1.0), KIND_SUPPORT)
		_add(_away_from_marker(ctx, p), KIND_DROP)
	else:
		var mark := ctx.mark_of[p.id]
		if mark >= 0:
			_add(_goal_side_of(ctx, p, s.players[mark]), KIND_CHANNEL)
		if ctx.presser[p.team] == p.id and carrier >= 0:
			_add(_toward(cpos, p.pos, 0.8), KIND_CHECK_TO_FEET)
		# Cover the lane to the man THIS defender is assigned to, not to the team's
		# best option. Scoring the shared top threats put every defender on the
		# same two lane points — nine players converging on two spots, measured as
		# crowded_tick_share doubling while the mean barely moved. The assignment
		# is already unique per defender (6.7.2), so keying cover to it is
		# coordinated by construction rather than by another tie-break.
		if mark >= 0:
			_add(_lane_point(cpos, Perception.believed_position(ctx, p.id, mark), 0.55),
				KIND_SUPPORT)
		else:
			for o in _top_threats(ctx, 1 - p.team, 1):
				_add(_lane_point(cpos, Perception.believed_position(ctx, p.id, o), 0.55),
					KIND_SUPPORT)
		_add(_cover_depth(ctx, p), KIND_DROP)

func _add(v: Vector3, kind: int) -> void:
	_pos.append(v)
	_kind.append(kind)

# --- scoring ------------------------------------------------------------------

func _score_attacking(ctx: SimContext, p: PlayerState, c: Vector3, kind: int) -> float:
	var s := ctx.world
	var cfg := ctx.cfg
	var carrier := ctx.threat_carrier
	if carrier < 0:
		return -Vector3(c.x - p.pos.x, 0.0, c.z - p.pos.z).length()
	var cp: PlayerState = s.players[carrier]
	# 6.9: scored against where the runner BELIEVES the carrier is, not where the
	# carrier is. This is what produces the run made for a pass that was never on.
	var cpos := Perception.believed_position(ctx, p.id, carrier)

	# 6.6.3: an arrival point beyond the last defender scores ZERO rather than
	# negative — the player simply does not choose it. Offside is real (item 5),
	# so an agent that ignores this feeds the referee.
	var dir := Pitch.attack_dir(p.team)
	if carrier != p.id and (c.x - OffsideRule.second_last_defender_x(s, 1 - p.team)) * dir > 0.0 \
			and (c.x - Pitch.HALF_LENGTH) * dir > 0.0:
		return 0.0

	var to := Vector3(c.x - cpos.x, 0.0, c.z - cpos.z)
	var dist := to.length()
	var face := cp.facing_vec()
	var ang := 0.0
	if dist > 0.5:
		ang = rad_to_deg(acos(clampf((to.x * face.x + to.z * face.z) / dist, -1.0, 1.0)))
	var press := Pressure.at(c, p.team, s, cfg)
	var p_receive := Belief.pass_success(dist, ang, press, cp.attr(Attributes.A.SHORT_PASSING))
	# 6.4.1's score, not a bare p * xt. L3 6.6.2 writes the off-ball term without
	# a turnover component while 6.4.1 defines an option's value WITH one, and the
	# difference is measurable: without it a runner offers a low-probability option
	# into a good cell at no cost for the ball being lost there, which reads as
	# more shots, worse pass completion and shorter possessions all at once.
	# Risk appetite comes from the CARRIER, because the option belongs to the
	# carrier's option set (6.6.2) and it is their pass to decline.
	var lambda := Value.lambda_turnover(cp.attr01(Attributes.A.AGGRESSION))
	var recv := Value.score_option(ctx, p_receive, c, p.team, lambda)
	# a pass already in the air is worth taking seriously: it is not a hypothetical
	if kind == KIND_RECEIVE:
		recv = maxf(recv, 0.9 * Value.xt(ctx, c, p.team))
	else:
		# 6.6.2 asks for "the value of the TEAM's option set if the player were
		# there", and the formula beside it is the value of the player's own
		# option. The difference is the whole of the crowding: eight players each
		# individually correct to show for the ball all show for the ball. An
		# option a team-mate already offers from nearby adds nothing.
		recv = maxf(recv - _duplicate(ctx, p, c), 0.0)

	return cfg.f("ai.w_recv") * recv \
		+ cfg.f("ai.w_pull") * _displacement(ctx, p, c) \
		+ cfg.f("ai.w_shape") * _shape_fit(ctx, p, c)

## 6.6.2's decoy term: the metres the marker must move to follow, ESTIMATED from
## the marking assignment rather than simulated. It is what makes a run that never
## receives the ball worth making.
func _displacement(ctx: SimContext, p: PlayerState, c: Vector3) -> float:
	var m := Coordination.marker_of(ctx, p.id)
	if m < 0:
		return 0.0
	var mp := Perception.believed_position(ctx, p.id, m)
	var now := Vector3(p.pos.x - mp.x, 0.0, p.pos.z - mp.z).length()
	var then := Vector3(c.x - mp.x, 0.0, c.z - mp.z).length()
	return maxf(then - now, 0.0)

## The best option the team already has near this candidate. Subtracting it turns
## the individual score into a marginal one; team-mate positions are believed, not
## true (6.9), and Perception's per-tick cache means the whole loop costs one
## refresh per team-mate per decision however many candidates ask.
func _duplicate(ctx: SimContext, p: PlayerState, c: Vector3) -> float:
	var s := ctx.world
	var sigma := maxf(ctx.cfg.f("ai.dup_sigma"), 0.5)
	var dup := 0.0
	for o in s.active_ids:
		if o == p.id:
			continue
		var op: PlayerState = s.players[o]
		if op.team != p.team or op.is_gk:
			continue
		var t := ctx.threat[o]
		if t <= 0.0:
			continue
		var bp := Perception.believed_position(ctx, p.id, o)
		var d := Vector3(c.x - bp.x, 0.0, c.z - bp.z).length()
		dup = maxf(dup, t * exp(-(d * d) / (sigma * sigma)))
	return dup

## Item 7's term (7.6). Computed and weighted by zero for the whole of item 6, so
## that landing TEAM_SHAPE is a weight change rather than a new code path.
func _shape_fit(_ctx: SimContext, p: PlayerState, c: Vector3) -> float:
	var home := p.home_slot
	return -Vector3(c.x - home.x, 0.0, c.z - home.z).length()

func _score_defending(ctx: SimContext, p: PlayerState, c: Vector3, kind: int) -> float:
	var s := ctx.world
	var cfg := ctx.cfg
	var carrier := ctx.threat_carrier
	if carrier < 0:
		return -Vector3(c.x - s.ball.pos.x, 0.0, c.z - s.ball.pos.z).length()
	var cp: PlayerState = s.players[carrier]
	var cpos := Perception.believed_position(ctx, p.id, carrier)
	var sigma := maxf(cfg.f("ai.cover_sigma"), 0.5)
	var deny := 0.0
	for o in s.active_ids:
		var op: PlayerState = s.players[o]
		if op.team != cp.team or o == carrier:
			continue
		var t := ctx.threat[o]
		if t <= 0.0:
			continue
		deny += t * _cover(c, cpos, Perception.believed_position(ctx, p.id, o), sigma)
	# the designated presser is the one player whose job is the carrier itself
	# (6.7.3); for everyone else closing the carrier down is worth nothing, which
	# is what stops the whole team arriving at the ball
	if ctx.presser[p.team] == p.id and kind == KIND_CHECK_TO_FEET:
		deny += 0.6 * Value.xt(ctx, cpos, cp.team)
	# reachability: a cover position you cannot get to is not cover
	var travel := Reach.time_to_point_cached(p.id, c)
	return cfg.f("ai.w_deny") * deny - 0.02 * travel

## 1 when the candidate blocks the lane from carrier to option or stands on the
## option, falling off over `sigma`. The two terms are the same idea at different
## ends of the pass, which is why marking and cover-shadowing need no switch.
func _cover(c: Vector3, from: Vector3, to: Vector3, sigma: float) -> float:
	var lane := _dist_to_segment(c, from, to)
	var on_man := Vector3(c.x - to.x, 0.0, c.z - to.z).length()
	return maxf(exp(-(lane * lane) / (sigma * sigma)), exp(-(on_man * on_man) / (sigma * sigma)))

# --- candidate geometry -------------------------------------------------------

func _hold_shape(ctx: SimContext, p: PlayerState) -> Vector3:
	var ball := ctx.world.ball.pos
	var gain := 0.5
	match p.role:
		PlayerState.Role.DEF:
			gain = 0.55
		PlayerState.Role.MID:
			gain = 0.85
		PlayerState.Role.FWD:
			gain = 1.05
	return Pitch.clamp_to_pitch(Vector3(
		p.home_slot.x + (ball.x - Pitch.HALF_LENGTH) * gain, 0.0,
		p.home_slot.z + (ball.z - Pitch.HALF_WIDTH) * 0.35), 1.5)

func _toward(from: Vector3, to: Vector3, metres: float) -> Vector3:
	var d := Vector3(to.x - from.x, 0.0, to.z - from.z)
	var l := d.length()
	if l < 0.01:
		return from
	return Pitch.clamp_to_pitch(from + d * (minf(metres, l) / l), 1.0)

func _lane_point(from: Vector3, to: Vector3, frac: float) -> Vector3:
	return Pitch.clamp_to_pitch(Vector3(
		from.x + (to.x - from.x) * frac, 0.0, from.z + (to.z - from.z) * frac), 1.0)

func _channel_z(p: PlayerState, shift: int) -> float:
	var w := Pitch.WIDTH / float(Claims.CHANNELS)
	var ch := clampi(int(p.pos.z / w) + shift, 0, Claims.CHANNELS - 1)
	return (float(ch) + 0.5) * w

func _touchline_z(p: PlayerState) -> float:
	return 4.0 if p.pos.z < Pitch.HALF_WIDTH else Pitch.WIDTH - 4.0

func _away_from_marker(ctx: SimContext, p: PlayerState) -> Vector3:
	var m := Coordination.marker_of(ctx, p.id)
	if m < 0:
		return _hold_shape(ctx, p)
	var mp := Perception.believed_position(ctx, p.id, m)
	var away := Vector3(p.pos.x - mp.x, 0.0, p.pos.z - mp.z)
	if away.length() < 0.01:
		away = Vector3(-Pitch.attack_dir(p.team), 0.0, 0.0)
	return Pitch.clamp_to_pitch(p.pos + away.normalized() * 7.0, 1.0)

func _goal_side_of(ctx: SimContext, p: PlayerState, target: PlayerState) -> Vector3:
	var goal := Pitch.goal_mouth_centre(p.team)
	var tpos := Perception.believed_position(ctx, p.id, target.id)
	var to_goal := Vector3(goal.x - tpos.x, 0.0, goal.z - tpos.z)
	var l := to_goal.length()
	if l < 0.01:
		return tpos
	var tight := ctx.cfg.f("ai.mark_tightness") * (1.4 - 0.8 * p.attr01(Attributes.A.MARKING))
	return Pitch.clamp_to_pitch(tpos + to_goal * (tight / l), 0.5)

## The deepest sensible cover position: goal-side of the deepest opponent, on the
## defender's own channel. Without it a team that loses its shape has nothing
## pulling it back toward its own goal.
func _cover_depth(ctx: SimContext, p: PlayerState) -> Vector3:
	var s := ctx.world
	var dir := Pitch.attack_dir(p.team)
	var deepest := Pitch.goal_line_x(p.team)
	for i in s.active_ids:
		var o: PlayerState = s.players[i]
		if o.team == p.team:
			continue
		if (o.pos.x - deepest) * -dir > 0.0:
			deepest = o.pos.x
	return Pitch.clamp_to_pitch(Vector3(deepest + dir * 2.5, 0.0, _channel_z(p, 0)), 1.0)

func _top_threats(ctx: SimContext, attacking_team: int, n: int) -> PackedInt32Array:
	var ids := PackedInt32Array()
	var vals: Array[float] = []
	for i in ctx.world.active_ids:
		if ctx.world.players[i].team != attacking_team or ctx.threat[i] <= 0.0:
			continue
		ids.append(i)
		vals.append(ctx.threat[i])
	# selection sort over a handful of entries, descending by value then by id, so
	# equal threats resolve the same way every time (INVARIANT 2)
	var out := PackedInt32Array()
	for _k in range(mini(n, ids.size())):
		var best := -1
		var best_v := -INF
		for j in range(ids.size()):
			if out.has(ids[j]):
				continue
			if vals[j] > best_v:
				best_v = vals[j]
				best = ids[j]
		if best >= 0:
			out.append(best)
	return out

# --- plumbing -----------------------------------------------------------------

func _team_has_it(ctx: SimContext, p: PlayerState) -> bool:
	var t := Possession.team_in_possession(ctx.world, ctx.cfg)
	if t >= 0:
		return t == p.team
	# a loose ball belongs to whoever last played it deliberately, for the purpose
	# of deciding whether to attack the space or defend it
	var c := ctx.threat_carrier
	return c >= 0 and ctx.world.players[c].team == p.team

func _commitment_holds(ctx: SimContext, p: PlayerState) -> bool:
	# 6.5.1: an off-ball run breaks early when its channel is taken or the ball
	# leaves the third it was aimed at
	if not ctx.claims.is_free(Claims.zone_of(p.decision.target, p.team), p.id):
		return false
	return true

func _apply(_ctx: SimContext, p: PlayerState, target: Vector3) -> void:
	p.intent = PlayerState.Intent.SUPPORT
	p.kick_intent = null
	p.move_target = target
	var d := Vector3(target.x - p.pos.x, 0.0, target.z - p.pos.z).length()
	# work rate sets how hard a player runs to a position that is not the ball
	var wr := 0.55 + 0.45 * p.attr01(Attributes.A.WORK_RATE)
	p.move_speed_frac = clampf(d / 10.0, 0.2, 1.0) * wr

static func _dist_to_segment(pt: Vector3, a: Vector3, b: Vector3) -> float:
	var abx := b.x - a.x
	var abz := b.z - a.z
	var l2 := abx * abx + abz * abz
	if l2 < 1e-6:
		return Vector3(pt.x - a.x, 0.0, pt.z - a.z).length()
	var t := clampf(((pt.x - a.x) * abx + (pt.z - a.z) * abz) / l2, 0.0, 1.0)
	return Vector3(pt.x - (a.x + abx * t), 0.0, pt.z - (a.z + abz * t)).length()
