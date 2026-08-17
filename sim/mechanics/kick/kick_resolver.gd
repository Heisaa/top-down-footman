class_name KickResolver
extends RefCounted

## Interface shared by the stub and physical implementations (L2 2.2).
## Same interface, same event emissions, same downstream code — nothing below a
## mechanic can tell which implementation ran.

func resolve(_ctx: SimContext, _kicker: int, _intent: KickIntent) -> KickImpulse:
	push_error("KickResolver.resolve is abstract")
	return KickImpulse.none()

# --- shared helpers ----------------------------------------------------------

## Desired arrival speed at the target, by intent. Slower for a pass to feet,
## faster for a through ball played into space.
## Band (3.1): a firm ground pass covers 30 m in about 1.4 s. That only happens if
## the ball is still travelling hard when it arrives — a pass solved to arrive at
## walking pace is a floated ball that every defender in the county can intercept.
static func arrival_speed(intent: KickIntent, dist: float) -> float:
	match intent.kind:
		KickIntent.Kind.THROUGH_BALL:
			return clampf(6.0 + dist * 0.10, 6.0, 12.0)
		KickIntent.Kind.PASS:
			return clampf(7.0 + dist * 0.20, 7.0, 14.0)
		KickIntent.Kind.GK_DISTRIBUTION:
			return 9.0
		_:
			return 8.0

static func hang_time(dist: float) -> float:
	return clampf(0.75 + dist * 0.035, 0.8, 2.8)

## Which technical attribute governs this strike.
static func skill_attr(intent: KickIntent, dist: float) -> int:
	match intent.kind:
		KickIntent.Kind.SHOT:
			return Attributes.A.FINISHING if dist < 18.0 else Attributes.A.LONG_SHOTS
		KickIntent.Kind.CROSS:
			return Attributes.A.CROSSING
		KickIntent.Kind.GK_DISTRIBUTION:
			return Attributes.A.DISTRIBUTION
		KickIntent.Kind.CLEAR:
			return Attributes.A.LONG_PASSING
		_:
			return Attributes.A.SHORT_PASSING if dist < 25.0 else Attributes.A.LONG_PASSING

## The launch the player is trying to produce, before any error is applied.
static func intended_launch(ctx: SimContext, from: Vector3, intent: KickIntent, power: float) -> Vector3:
	var cfg := ctx.cfg
	var dist := Vector2(intent.target.x - from.x, intent.target.z - from.z).length()
	match intent.kind:
		KickIntent.Kind.SHOT:
			var speed := clampf(power, 12.0, cfg.f("kick.max_speed"))
			return Ballistics.aimed_launch(from, intent.target, speed, cfg)
		KickIntent.Kind.CLEAR:
			return Ballistics.lofted_launch(from, intent.target, 2.4, cfg)
		KickIntent.Kind.CROSS:
			return Ballistics.lofted_launch(from, intent.target, hang_time(dist), cfg)
		_:
			if intent.lofted:
				return Ballistics.lofted_launch(from, intent.target, hang_time(dist), cfg)
			return Ballistics.ground_launch(from, intent.target,
				arrival_speed(intent, dist) * intent.pace, cfg)
