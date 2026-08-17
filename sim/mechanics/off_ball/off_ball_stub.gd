class_name OffBallStub
extends OffBallResolver

## L2 2.6: spring toward a formation slot offset by ball position — critically
## damped, no marking, no runs, no pressing. This is the least realistic part of
## the slice and is replaced wholesale in items 6 and 7; its only job here is to
## keep the ball moving so the terminal mechanics get exercised.

func update(ctx: SimContext, pid: int) -> void:
	var s := ctx.world
	var p: PlayerState = s.players[pid]
	var ball := s.ball.pos
	# Role-scaled tracking of the ball. A flat spring leaves the forwards behind
	# the ball once it passes the halfway line, so nothing ever gets in front of
	# it; the gain per line is the crudest possible stand-in for item 7's shape.
	var gain := 0.5
	match p.role:
		PlayerState.Role.DEF:
			gain = 0.55
		PlayerState.Role.MID:
			gain = 0.85
		PlayerState.Role.FWD:
			gain = 1.05
	var off_x := (ball.x - Pitch.HALF_LENGTH) * gain
	var off_z := (ball.z - Pitch.HALF_WIDTH) * 0.35
	var target := Vector3(p.home_slot.x + off_x, 0.0, p.home_slot.z + off_z)
	target = Pitch.clamp_to_pitch(target, 1.5)
	p.intent = PlayerState.Intent.SUPPORT
	p.move_target = target
	var d := Vector3(target.x - p.pos.x, 0.0, target.z - p.pos.z).length()
	p.move_speed_frac = clampf(d / 12.0, 0.25, 1.0)
	p.kick_intent = null
