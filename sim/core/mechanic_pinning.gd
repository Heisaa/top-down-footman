class_name MechanicPinning
extends RefCounted

## Per-mechanic pinning (L3 1.7.7).
##
## Scenarios declare only what is REAL (default STUB) so a new mechanic never
## silently switches on inside an existing isolation test. Full matches invert it
## (default REAL with an optional stub list).

var default_mode: int = Mechanics.Mode.STUB
var overrides: Dictionary = {}   # Mechanics.M -> Mechanics.Mode

static func all_stub() -> MechanicPinning:
	var p := MechanicPinning.new()
	p.default_mode = Mechanics.Mode.STUB
	return p

static func all_real() -> MechanicPinning:
	var p := MechanicPinning.new()
	p.default_mode = Mechanics.Mode.REAL
	return p

## Match form: everything that HAS a real implementation is real; the rest stay
## stubbed. This is the honest default for a full match while items 6-9 are
## unbuilt — pinning an unimplemented mechanic real is an error, not a silent
## fallback (see validate()).
static func implemented_real() -> MechanicPinning:
	var p := all_real()
	for m in range(Mechanics.COUNT):
		if not Mechanics.has_real(m):
			p.overrides[m] = Mechanics.Mode.STUB
	return p

## Scenario form: default stub, listed mechanics real.
static func real_list(ms: Array) -> MechanicPinning:
	var p := all_stub()
	for m in ms:
		p.overrides[int(m)] = Mechanics.Mode.REAL
	return p

## Match form: default real, listed mechanics stubbed.
static func stub_list(ms: Array) -> MechanicPinning:
	var p := all_real()
	for m in ms:
		p.overrides[int(m)] = Mechanics.Mode.STUB
	return p

static func from_dict(d: Dictionary) -> MechanicPinning:
	var p := MechanicPinning.new()
	p.default_mode = Mechanics.Mode.REAL if String(d.get("default", "stub")) == "real" else Mechanics.Mode.STUB
	for n in d.get("real", []):
		var m := Mechanics.id_of(String(n))
		if m >= 0:
			p.overrides[m] = Mechanics.Mode.REAL
		else:
			p.overrides[-1] = Mechanics.Mode.REAL  # marks an unknown id; validate() reports it
			p._unknown.append(String(n))
	for n in d.get("stub", []):
		var m2 := Mechanics.id_of(String(n))
		if m2 >= 0:
			p.overrides[m2] = Mechanics.Mode.STUB
		else:
			p._unknown.append(String(n))
	p.overrides.erase(-1)
	return p

var _unknown: PackedStringArray = PackedStringArray()

func mode_of(m: int) -> int:
	return int(overrides.get(m, default_mode))

func is_real(m: int) -> bool:
	return mode_of(m) == Mechanics.Mode.REAL

func real_ids() -> PackedInt32Array:
	var out := PackedInt32Array()
	for m in range(Mechanics.COUNT):
		if is_real(m):
			out.append(m)
	return out

## Prerequisite-closure check plus "a real implementation actually exists".
func validate() -> Array[String]:
	var errs: Array[String] = []
	for n in _unknown:
		errs.append("unknown mechanic id: %s" % n)
	for m in range(Mechanics.COUNT):
		if not is_real(m):
			continue
		if not Mechanics.has_real(m):
			errs.append("%s pinned real but has no real implementation yet" % Mechanics.name_of(m))
		for r in Mechanics.requires_of(m):
			if not is_real(int(r)):
				errs.append("%s pinned real requires %s, which is stubbed" %
					[Mechanics.name_of(m), Mechanics.name_of(int(r))])
	return errs

func highest_real_layer() -> int:
	var hi := 0
	for m in real_ids():
		hi = max(hi, Mechanics.layer_of(m))
	return hi

func describe() -> String:
	var parts := PackedStringArray()
	for m in range(Mechanics.COUNT):
		if is_real(m):
			parts.append(Mechanics.name_of(m))
	return "default=%s real=[%s]" % [
		"real" if default_mode == Mechanics.Mode.REAL else "stub",
		", ".join(parts)]

## Stable identity of a pinning — part of a scenario's identity (L3 1.7.7).
func hash_id() -> int:
	var acc := 1469598103
	acc = (acc * 31 + default_mode) & 0x7fffffff
	for m in range(Mechanics.COUNT):
		acc = (acc * 31 + (1 if is_real(m) else 0)) & 0x7fffffff
	return acc
