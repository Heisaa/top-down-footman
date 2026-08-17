class_name FoulReal
extends FoulRule

## L2 5.3. Foul probability from closing speed, approach angle, whether the ball
## was played first, and contact point — scaled by aggression and tackling, so a
## skilled tackler commits fewer fouls for the same attempt.
##
## Foul rate PER CONTACT is a preserved metric; fouls per match is compressed.

func judge(ctx: SimContext, rec: ContactRecord) -> FoulDecision:
	var cfg := ctx.cfg
	var s := ctx.world
	var d := FoulDecision.new()
	if rec.aggressor < 0 or rec.victim < 0:
		return d
	var a: PlayerState = s.players[rec.aggressor]
	var v: PlayerState = s.players[rec.victim]

	var p_foul: float = cfg.f("rules.foul_base")
	p_foul += cfg.f("rules.foul_speed_term") * clampf(rec.closing_speed, 0.0, 8.0)
	if rec.from_behind():
		p_foul += cfg.f("rules.foul_behind_term")
	if rec.ball_played_first:
		p_foul *= cfg.f("rules.foul_ball_first_mult")
	p_foul *= (0.70 + 0.70 * a.attr01(Attributes.A.AGGRESSION))
	p_foul *= (1.35 - 0.70 * a.attr01(Attributes.A.TACKLING))
	p_foul = clampf(p_foul, 0.0, 0.95)

	var r := ctx.rng.stream(RngBank.Stream.REFEREE)
	var roll := r.randf()
	var is_foul := roll < p_foul
	# 5.8: foul judgement is deliberately imperfect — marginal decisions add
	# texture at low cost, unlike wrong offside calls.
	var err: float = cfg.f("rules.referee_error_rate")
	if err > 0.0 and r.randf() < err:
		is_foul = not is_foul
	if not is_foul:
		return d

	d.is_foul = true
	d.offender = rec.aggressor
	d.victim = rec.victim
	d.pos = rec.contact_point
	d.severity = clampf(
		0.35 * clampf(rec.closing_speed / 8.0, 0.0, 1.0)
		+ (0.35 if rec.from_behind() else 0.0)
		+ 0.30 * a.attr01(Attributes.A.AGGRESSION)
		+ r.randfn(0.0, 0.12), 0.0, 1.0)

	if rec.in_penalty_area_of >= 0 and rec.in_penalty_area_of == v.opponent_team():
		d.penalty = true

	if d.severity > cfg.f("rules.card_red_threshold"):
		d.card = FoulDecision.Card.RED
	elif d.severity > cfg.f("rules.card_yellow_threshold"):
		d.card = FoulDecision.Card.YELLOW
	elif Cards.denies_obvious_goalscoring_opportunity(ctx, rec):
		d.card = FoulDecision.Card.RED
	return d
