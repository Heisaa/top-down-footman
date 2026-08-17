class_name LooseBallResolver
extends RefCounted

## L2 4.3. The default state of the simulation, not an edge case. The behaviour
## that matters is NOT committing: when a teammate is clearly favourite, the
## second player shapes to receive rather than converging.

func commit(_ctx: SimContext, _pid: int) -> bool:
	return true

## Whether a goalkeeper counts as a claimant for this ball. Outfield players defer
## to whoever is favourite, so a keeper who is nominally nearest but is never
## coming for it (a cross to the back post, say) must not be counted — otherwise
## nobody goes.
static func keeper_claims(s: WorldState, team: int) -> bool:
	var b := s.ball
	if not Pitch.in_penalty_area(team, b.pos):
		return false
	if Pitch.in_six_yard(team, b.pos):
		return true
	return b.pos.y < 2.5 and Pitch.dist_to_goal(b.pos, team) < 10.0
