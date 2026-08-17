class_name Cards
extends RefCounted

## L2 5.5. Accumulation on the referee's per-player record. Second yellow and
## straight red both reduce the team to ten — which item 7 must handle as a
## formation with a missing role, not a crash.
##
## Red cards are rare (~0.15/match), so their band only becomes meaningful on a
## reference batch (L3 1.7.6).

static func apply(ctx: SimContext, offender: int, card: int) -> void:
	if card == FoulDecision.Card.NONE:
		return
	var s := ctx.world
	var p: PlayerState = s.players[offender]
	var sent_off := false
	if card == FoulDecision.Card.RED:
		sent_off = true
	else:
		p.yellow_cards += 1
		if p.yellow_cards >= 2:
			sent_off = true
	ctx.emit(EventTypes.CARD, offender, p.team, p.pos,
		{"card": "red" if sent_off else "yellow", "yellows": p.yellow_cards})
	if sent_off:
		p.sent_off = true
		p.deactivate()
		s.rebuild_active()

## Denial of an obvious goalscoring opportunity: a geometry test against Reach and
## the goal, not a special case in the foul model.
static func denies_obvious_goalscoring_opportunity(ctx: SimContext, rec: ContactRecord) -> bool:
	var s := ctx.world
	if rec.victim < 0:
		return false
	var v: PlayerState = s.players[rec.victim]
	var attacking_goal := 1 - v.team
	var dist := Pitch.dist_to_goal(v.pos, attacking_goal)
	if dist > 30.0:
		return false
	if Pitch.goal_angle(v.pos, attacking_goal) < 0.12:
		return false
	# was anyone but the keeper covering?
	var covering := 0
	for i in s.active_ids:
		var o: PlayerState = s.players[i]
		if o.team == v.team or o.is_gk or i == rec.aggressor:
			continue
		if (o.pos.x - v.pos.x) * Pitch.attack_dir(v.team) > 0.0 \
				and Vector3(o.pos.x - v.pos.x, 0.0, o.pos.z - v.pos.z).length() < 12.0:
			covering += 1
	return covering == 0 and Reach.time_to_point_cached(rec.victim, s.ball.pos) < 0.8
