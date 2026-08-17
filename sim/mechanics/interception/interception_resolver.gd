class_name InterceptionResolver
extends RefCounted

## L2 4.2. With a free ball this is the mechanic that generates most turnovers,
## and the real implementation needs no probability at all: if the capsule
## intersects the swept path and Reach says the player gets there in time,
## contact happens. Whether they CONTROL it is the first touch's problem (3.6).

func allows_contact(_ctx: SimContext, _pid: int) -> bool:
	return true

## Seconds of head start the player gets when reading a pass.
func reaction_lead(_ctx: SimContext, _pid: int) -> float:
	return 0.0
