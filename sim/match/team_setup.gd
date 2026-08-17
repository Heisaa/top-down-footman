class_name TeamSetup
extends RefCounted

## Builds the 22-player roster. Attributes are drawn from Stream.SETUP, so a
## change to any model leaves the roster bit-identical across a paired run (1.3).
##
## The default fixture is SYMMETRIC — team 1 gets team 0's attribute block. That
## makes the fixture the right instrument for measuring the lower-index tiebreak
## bias in simultaneous contacts (4.8): any home advantage in a symmetric fixture
## has to come from the code, not the players.

static func build(ctx: SimContext) -> void:
	var s := ctx.world
	var cfg := ctx.cfg
	var r := ctx.rng.stream(RngBank.Stream.SETUP)
	var mean: float = cfg.f("setup.attr_mean")
	var sd: float = cfg.f("setup.attr_sd")
	var symmetric: bool = cfg.b("setup.symmetric_teams")

	var home_blocks: Array = []
	for idx in range(11):
		var block := Attributes.neutral_block()
		for a in range(Attributes.COUNT):
			block[a] = clampf(r.randfn(mean, sd), 20.0, 95.0)
		_apply_role_profile(block, idx)
		home_blocks.append(block)

	for i in range(WorldState.PLAYER_COUNT):
		var p: PlayerState = s.players[i]
		var idx := i if i < 11 else i - 11
		p.active = true
		p.sent_off = false
		p.yellow_cards = 0
		p.team = 0 if i < 11 else 1
		p.is_gk = idx == 0
		p.role = Formation.role_for(idx)
		p.home_slot = Formation.slot_for(p.team, idx)
		p.pos = p.home_slot
		p.vel = Vector3.ZERO
		p.facing = 0.0 if p.team == 0 else PI
		p.intent = PlayerState.Intent.IDLE
		p.kick_intent = null
		p.stride_phase = float(idx) / 11.0
		p.stride_adjust = 1.0
		p.touch_lockout = 0
		p.reach_bonus = 0.0
		p.jump_t = 0.0
		p.head_height = 0.0
		if i < 11 or symmetric:
			p.attrs = (home_blocks[idx] as PackedFloat32Array).duplicate()
		else:
			var block2 := Attributes.neutral_block()
			for a in range(Attributes.COUNT):
				block2[a] = clampf(r.randfn(mean, sd), 20.0, 95.0)
			_apply_role_profile(block2, idx)
			p.attrs = block2
	s.rebuild_active()

## Role profiles: keepers are keepers, defenders defend, forwards finish. Small
## shifts only — the point of the neutral baseline is that a scenario measures the
## model, not a particular player (L3 1.7.3).
static func _apply_role_profile(block: PackedFloat32Array, idx: int) -> void:
	var role := Formation.role_for(idx)
	match role:
		PlayerState.Role.GK:
			for a in [Attributes.A.REFLEXES, Attributes.A.HANDLING, Attributes.A.REACH,
					Attributes.A.GK_POSITIONING, Attributes.A.DISTRIBUTION,
					Attributes.A.COMMAND_OF_AREA]:
				block[a] = clampf(block[a] + 18.0, 20.0, 95.0)
			for a2 in [Attributes.A.FINISHING, Attributes.A.LONG_SHOTS, Attributes.A.CROSSING,
					Attributes.A.TACKLING]:
				block[a2] = clampf(block[a2] - 20.0, 10.0, 95.0)
		PlayerState.Role.DEF:
			block[Attributes.A.TACKLING] = clampf(block[Attributes.A.TACKLING] + 10.0, 20.0, 95.0)
			block[Attributes.A.MARKING] = clampf(block[Attributes.A.MARKING] + 10.0, 20.0, 95.0)
			block[Attributes.A.HEADING] = clampf(block[Attributes.A.HEADING] + 8.0, 20.0, 95.0)
			block[Attributes.A.FINISHING] = clampf(block[Attributes.A.FINISHING] - 12.0, 10.0, 95.0)
		PlayerState.Role.MID:
			block[Attributes.A.SHORT_PASSING] = clampf(block[Attributes.A.SHORT_PASSING] + 8.0, 20.0, 95.0)
			block[Attributes.A.WORK_RATE] = clampf(block[Attributes.A.WORK_RATE] + 8.0, 20.0, 95.0)
		PlayerState.Role.FWD:
			block[Attributes.A.FINISHING] = clampf(block[Attributes.A.FINISHING] + 12.0, 20.0, 95.0)
			block[Attributes.A.OFF_BALL] = clampf(block[Attributes.A.OFF_BALL] + 10.0, 20.0, 95.0)
			block[Attributes.A.TACKLING] = clampf(block[Attributes.A.TACKLING] - 12.0, 10.0, 95.0)
