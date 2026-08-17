class_name NoopMechanic
extends RefCounted

## Shared stub for mechanics whose interface does not exist yet (layers 7-9 and
## the set pieces of item 8). They are in the registry so that pinning, the
## prerequisite DAG and the CI attribute check are complete from day one; their
## behaviour is deliberately nothing.
##
## When the owning item lands, this is replaced by a real interface plus a real
## stub — not deleted (INVARIANT 6).

var mechanic: int = -1

static func for_mechanic(m: int) -> NoopMechanic:
	var n := NoopMechanic.new()
	n.mechanic = m
	return n
