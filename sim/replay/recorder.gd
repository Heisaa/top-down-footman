class_name Recorder
extends RefCounted

## L2 1.5. A replay is just (seed, config, git_sha) — a few hundred bytes, because
## the sim is deterministic and takes no input. Playback re-runs the sim.
##
## Periodic full snapshots exist so a viewer can scrub without replaying from
## kickoff, and so a divergence hunt can bisect.

var period: int = 60
var snapshots: Array[PackedByteArray] = []
var ticks: PackedInt32Array = PackedInt32Array()
var header: Dictionary = {}

static func make(cfg: SimConfig, seed: int, git_sha: String) -> Recorder:
	var r := Recorder.new()
	r.period = cfg.snapshot_period
	r.header = {
		"seed": seed,
		"config": cfg.config_name,
		"config_hash": cfg.content_hash(),
		"git_sha": git_sha,
		"snapshot_period": r.period,
		"pinning": cfg.pinning.describe(),
	}
	return r

func maybe_snapshot(ctx: SimContext) -> void:
	if period <= 0:
		return
	if ctx.world.tick % period != 0:
		return
	snapshots.append(ctx.world.snapshot())
	ticks.append(ctx.world.tick)

func nearest_index(tick: int) -> int:
	var best := -1
	for i in range(ticks.size()):
		if ticks[i] <= tick:
			best = i
		else:
			break
	return best

func save(path: String) -> void:
	var dir := path.get_base_dir()
	if not DirAccess.dir_exists_absolute(dir):
		DirAccess.make_dir_recursive_absolute(dir)
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_error("cannot write replay: %s" % path)
		return
	f.store_line(JSON.stringify(header))
	f.store_32(snapshots.size())
	for i in range(snapshots.size()):
		f.store_32(ticks[i])
		f.store_32(snapshots[i].size())
		f.store_buffer(snapshots[i])
	f.close()

static func load_file(path: String) -> Recorder:
	var r := Recorder.new()
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_error("cannot read replay: %s" % path)
		return r
	var v: Variant = JSON.parse_string(f.get_line())
	if typeof(v) == TYPE_DICTIONARY:
		r.header = v
		r.period = int(r.header.get("snapshot_period", 60))
	var n := f.get_32()
	for i in range(n):
		var t := f.get_32()
		var size := f.get_32()
		r.ticks.append(t)
		r.snapshots.append(f.get_buffer(size))
	f.close()
	return r
