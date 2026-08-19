class_name OffsideRule
extends RefCounted

## Interface. The stub does nothing (offside is deferred by 2.7); the real
## implementation is the two-stage law in 5.2.

func on_kick(_ctx: SimContext, _kicker: int, _intent: KickIntent) -> void:
	pass

func adjudicate(_ctx: SimContext, _toucher: int) -> void:
	pass

func reset() -> void:
	pass

## Where the offside line is, as one definition both the referee and the agent
## read. The attacking side has to know this to avoid feeding the referee (6.6.3),
## and two definitions of the same line would drift apart silently — an agent that
## believes it is onside by a definition the referee does not share is a bug that
## looks like bad luck.
##
## Returns the x of the second-last defender, in pitch coordinates.
static func second_last_defender_x(s: WorldState, defending_team: int) -> float:
	var dir := Pitch.attack_dir(1 - defending_team)
	var xs: Array[float] = []
	for i in s.active_ids:
		if s.players[i].team == defending_team:
			xs.append(s.players[i].pos.x * dir)
	if xs.size() < 2:
		return Pitch.goal_line_x(defending_team)
	xs.sort()
	return xs[xs.size() - 2] * dir
