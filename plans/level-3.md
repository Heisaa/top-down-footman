# 3D Football Match Simulation — Level 3 Plan

## 1.7 Scenario harness

Files: `tools/scenario_harness.gd`, `tools/scenario_spec.gd`, `tools/termination.gd`, `scenarios/*.json`

### 1.7.1 Scenario definition format

Declarative JSON, one file per scenario, no code. Anything needing code is a missing predicate in the standard library (1.7.4), not a reason to make scenarios scriptable.

```json
{
  "id": "shot_12m_unmarked",
  "owner_layer": 3,
  "trials": 2000,
  "mechanics": { "default": "stub", "real": ["BALL_PHYSICS", "LOCOMOTION", "KICK"] },
  "belief_source": true,
  "ball": { "pos": [93.0, 0.11, 34.0], "jitter": [1.5, 0, 2.5] },
  "placements": [
    { "role": "shooter", "team": 0, "pos": [92.0, 0, 34.0], "jitter": [1.0, 0, 2.0],
      "facing_deg": 0, "attributes": { "finishing": 70, "composure": 70 } },
    { "role": "gk", "team": 1, "pos": [104.0, 0, 34.0], "gk": true }
  ],
  "terminate": ["GOAL", "BALL_OUT", "GK_HOLDS", { "TICK_LIMIT": 300 }],
  "outcomes": ["GOAL", "SAVED", "OFF_TARGET", "BLOCKED", "NO_SHOT"],
  "bands": { "GOAL": [0.32, 0.40], "NO_SHOT": [0.0, 0.03] }
}
```

```gdscript
class_name ScenarioSpec
var id: String
var owner_layer: int
var trials: int
var layer_modes: Dictionary          # layer_id:int -> "real"|"stub"
var ball: BallPlacement
var placements: Array[Placement]
var terminate: Array[TerminationSpec]
var outcomes: PackedStringArray
var bands: Dictionary                # outcome -> Vector2

static func load(path: String) -> ScenarioSpec
func validate() -> Array[String]     # fail loudly at load, not mid-run
```

`validate()` rejects unknown attribute names, bands on undeclared outcomes, unknown mechanic ids, pinnings that violate the mechanic dependency DAG, and `belief_source: true` on any scenario pinning a layer-5+ mechanic real (6.2 — keeps belief fitting one-directional) — cheap checks that catch the majority of scenario-authoring mistakes before 2,000 trials run.

### 1.7.2 Partial worlds via inert players

Scenarios place four players, not twenty-two. Two ways to do that, and the choice leaks into every system in the sim:

- **Variable-length player array** — every system must handle "there is no goalkeeper", "there are no defenders". Null checks and length branches everywhere, forever.
- **Fixed 22 with an `active` flag** — unplaced players exist but sit inert far off-pitch, excluded from every query.

Take the second. `PlayerState` gains `active: bool`; `WorldState` maintains `active_ids: PackedInt32Array`, rebuilt only when activity changes. All iteration goes through `active_ids`. Systems never learn that partial worlds exist, array indices stay stable, and a full match is just the case where all 22 are active. Inert players are parked at `y = -100` so any accidental interaction is obvious rather than subtle.

This needs to land in 1.1's data model, before any system iterates players directly.

### 1.7.3 Placement and deterministic jitter

```gdscript
class_name Placement
var role: String                 # label for reporting, not identity
var team: int
var pos: Vector3
var jitter: Vector3              # uniform box half-extents, per trial
var facing_deg: float
var facing_jitter_deg: float
var velocity: Vector3            # players can start already moving
var attributes: Dictionary       # sparse overrides on a neutral 50 baseline
var gk: bool
```

Jitter is essential — 2,000 trials from an identical start would measure only RNG spread inside the models, not robustness across nearby positions. Every jitter draw comes from `Stream.SCENARIO`, so it's reproducible and, critically, *independent of the model streams*: changing the kick model doesn't shift where players spawn, so scenario runs stay paired across changes exactly as full matches do (1.6).

Attributes default to a flat 50 so a scenario measures the *model*, not a particular player. Scenarios that specifically probe attribute sensitivity sweep one attribute across trials and report the response curve.

### 1.7.4 Termination predicate library

Standard predicates, composed with OR; the first to fire ends the trial and labels the outcome.

```gdscript
enum Term { GOAL, BALL_OUT, GK_HOLDS, BALL_STOPPED, POSSESSION_CHANGED,
            ENTERED_ZONE, LEFT_ZONE, TICK_LIMIT, SHOT_TAKEN, TOUCH_COUNT }
```

Every scenario must include `TICK_LIMIT` — `validate()` enforces it. A trial that can't terminate is the scenario-harness version of a deadlocked match, and with 2,000 trials it's a hang, not a slow run.

`BALL_STOPPED` needs care with a free ball: "stopped" means speed below threshold *and* no active player within reach, otherwise it fires mid-dribble.

### 1.7.5 Trial runner and outcome classification

```gdscript
class_name ScenarioRunner
func run(spec: ScenarioSpec, seed_base: int) -> ScenarioResult
func run_one(spec: ScenarioSpec, trial_seed: int) -> TrialOutcome

class_name TrialOutcome
var outcome: String
var ticks: int
var events: Array                # the trial's slice of the 1.4 event log
var seed: int

class_name ScenarioResult
var spec_id: String
var counts: Dictionary           # outcome -> int
var rates: Dictionary            # outcome -> float
var ci: Dictionary               # outcome -> Vector2, Wilson 95%
var band_status: Dictionary      # outcome -> PASS|FAIL|UNDERPOWERED
```

Trial seeds are `hash(seed_base, spec_id, trial_index)` — so adding trials to a scenario doesn't change the trials already there, and two scenarios never share a draw sequence by accident.

Outcome classification reads the event log rather than inspecting world state at termination. Same substrate as match metrics, so a conversion rate means the same thing in a scenario and in a full match.

### 1.7.6 Band assertions and statistical power

Proportions get Wilson intervals, not normal approximations — the normal approximation is visibly wrong at the low rates that matter here (corner-to-goal at 3%, red cards at 1%).

| Trials | 95% CI half-width at p≈0.32 | at p≈0.03 |
|---|---|---|
| 200 | ±6.5 pp | ±2.6 pp |
| 500 | ±4.1 pp | ±1.7 pp |
| 2,000 | ±2.0 pp | ±0.8 pp |
| 5,000 | ±1.3 pp | ±0.5 pp |

A band narrower than the CI reports `UNDERPOWERED`, never `PASS` — the harness refuses to certify what it can't resolve. `validate()` warns at authoring time when `trials` is too low for the declared band, so this is caught before the run rather than after.

### 1.7.7 Per-mechanic pinning

The mechanism that makes a scenario an isolation test rather than an integration test. Pinning is **per mechanic**, not per layer — isolating the shot model from the goalkeeper means both must be independently switchable, and they live in the same layer.

`sim/core/mechanics.gd` holds a flat registry, each entry declaring its owning layer and its hard prerequisites:

```gdscript
enum Mechanic {
  BALL_PHYSICS, LOCOMOTION, KICK, FIRST_TOUCH, DRIBBLE, HEADER, GK_HANDS,        # L3
  INTERCEPTION, TACKLE, SHIELD, GROUND_DUEL, AERIAL_DUEL, LOOSE_BALL,            # L4
  OFFSIDE, FOUL, RESTART,                                                        # L5
  OFF_BALL, ON_BALL_DECISION, GK_POSITIONING,                                    # L6
  TEAM_SHAPE, PRESS, PHASE,                                                      # L7
  SET_PIECE_CORNER, SET_PIECE_FK, SET_PIECE_THROW, SET_PIECE_PEN,                # L8
  STAMINA, MOMENTUM, SUBSTITUTION                                                # L9
}

const META := {
  Mechanic.KICK:        { layer = 3, requires = [Mechanic.BALL_PHYSICS] },
  Mechanic.FIRST_TOUCH: { layer = 3, requires = [Mechanic.BALL_PHYSICS, Mechanic.LOCOMOTION] },
  Mechanic.TACKLE:      { layer = 4, requires = [Mechanic.BALL_PHYSICS, Mechanic.LOCOMOTION] },
  Mechanic.AERIAL_DUEL: { layer = 4, requires = [Mechanic.BALL_PHYSICS, Mechanic.HEADER] },
  Mechanic.OFFSIDE:     { layer = 5, requires = [Mechanic.KICK] },
  # ...
}
```

**The `requires` DAG is the plan's dependency list made executable.** Pinning `KICK` real while `BALL_PHYSICS` is stubbed is not an experiment — a carefully modelled impulse applied to a ball that teleports measures nothing. `validate()` computes the prerequisite closure and rejects the scenario at load, so the "my change didn't work because a prerequisite was missing" failure mode is caught in milliseconds instead of after 2,000 trials and an afternoon of confusion.

**Inverted defaults for scenarios.** A scenario declares only what is *real*; everything else defaults to stub. This matters as the project grows: adding a new mechanic never silently switches on inside existing scenarios, so old isolation tests keep testing what they were written to test. Full-match runs invert it — `default: "real"` with an optional stub list.

```gdscript
class_name MechanicPinning
var default_mode: int                  # Mode.STUB for scenarios, Mode.REAL for matches
var overrides: Dictionary              # Mechanic -> Mode
func mode_of(m: int) -> int
func validate() -> Array[String]       # prerequisite-closure check

class_name MechanicSet
var ball_physics: BallPhysics          # statically typed fields, resolved once at run start
var kick: KickResolver
var first_touch: FirstTouchResolver
# ...
static func resolve(p: MechanicPinning) -> MechanicSet
```

Resolution happens once per run into statically typed fields — no dictionary lookup or Variant dispatch on the per-tick path (1.10, lever 1).

Each mechanic is a directory with a shared interface and two implementations that coexist permanently: `sim/mechanics/kick/{kick_resolver.gd, kick_stub.gd, kick_physical.gd}`. Stubs are maintained code with their own tests, not scaffolding awaiting deletion.

That's the cost, and it's real: roughly a 10–15% ongoing tax on every mechanic. What it buys is that "did my change fail, or was a prerequisite missing?" stops being answerable only by judgement.

A scenario's pinning is part of its identity — the same placements at different pinnings are two different tests, and the report labels them separately.

### 1.7.8 Starter catalogue

Thirteen scenarios, each owned by one layer. Shooting, penalty and corner bands are now anchored to published event-data aggregates; the rest remain estimates and are marked as such. Replacing an `est.` band with a measured one is always an improvement and never needs discussion.

| Scenario | Owner | Real mechanics (beyond *core*) | Primary band | Source |
|---|---|---|---|---|
| `pass_30m_ground_unpressured` | 3 | KICK, FIRST_TOUCH | completion 0.85–0.92 | est. |
| `shot_6m_close_range` | 3 | KICK | goal 0.40–0.48 | **data** |
| `shot_12m_unmarked` | 3 | KICK | goal 0.22–0.32 | **data** |
| `shot_18m_pressured` | 3 | KICK, INTERCEPTION | goal 0.03–0.06 | **data** |
| `shot_25m_long_range` | 3 | KICK | goal 0.015–0.03 | **data** |
| `first_touch_under_pressure` | 3 | KICK, FIRST_TOUCH, TACKLE | retained 0.70–0.80 | est. |
| `one_v_one_gk` | 3 | KICK, GK_HANDS, GK_POSITIONING | goal 0.30–0.38 | est. |
| `aerial_duel_back_post` | 4 | KICK, HEADER, AERIAL_DUEL | attacker wins 0.40–0.50 | part. |
| `tackle_from_behind` | 4 | DRIBBLE, TACKLE, FOUL | foul 0.15–0.25 | est. |
| `loose_ball_scramble` | 4 | LOOSE_BALL, FIRST_TOUCH | resolved <90 ticks, 0.90+ | design |
| `through_ball_channel` | 6 | KICK, FIRST_TOUCH, OFFSIDE, OFF_BALL, ON_BALL_DECISION | completion 0.50–0.62 | est. |
| `penalty` | 8 | KICK, GK_HANDS, SET_PIECE_PEN | goal 0.75–0.79 | **data** |
| `corner_inswing` | 8 | KICK, HEADER, AERIAL_DUEL, SET_PIECE_CORNER | goal 0.020–0.035 | **data** |

*core* = `BALL_PHYSICS, LOCOMOTION`, real in every scenario — nothing measures anything without them.

**Provenance.** `data` = derived from published event-data aggregates (below). `part.` = partly constrained by data. `est.` = still my estimate, and the first thing to replace when you pull the StatsBomb open dataset yourself.

**Sources for the shooting bands** — open-play conversion by distance, all shots at the 2022 World Cup (StatsBomb open data, penalties excluded):

| Distance | Shots | Actual conversion |
|---|---|---|
| 0–6 yd | 50 | 44% |
| 6–12 yd | 314 | 19% |
| 12–18 yd | 366 | 13% |
| 18–24 yd | 314 | 5% |
| 24–40 yd | 381 | 2% |

Mean shot value across the tournament was 0.107 xG. **Read the bands against this correctly:** those are *all* shots in each band, pressured and clean together. `shot_12m_unmarked` is deliberately set above its band average (0.22–0.32 against 13%) because it isolates a clean look; `shot_18m_pressured` sits below its 5% band for the same reason inverted. The distance table is the anchor — the adjustment for pressure is the estimate.

Other sourced values: penalties convert at ~0.76–0.79 across models and are the one dead-ball situation that is reliably a good chance; corners produce a goal 2–4% of the time, with inswingers at ~2.7% and outswingers ~2.2%; aerial duels are logged as matched pairs so the league-wide rate is 50% by construction, with ~60%+ marking a genuinely dominant aerial player.

The catalogue grows as layers land; it's not fixed at ten. But each new scenario declares an owner layer, or it becomes an integration test wearing a scenario's clothes.

### 1.7.9 Trial replay

Any trial is `(spec_id, trial_seed)`, so replaying one in the editor is loading the spec and re-running that seed. `--replay shot_12m_unmarked:1447` opens the viewer on that trial.

The workflow that matters: a scenario fails its band, the report lists the seeds of the ten most anomalous trials, and you watch them. Numbers say the rate is wrong; watching says *why* — the shooter is planting on the wrong foot, or the free ball is squirting past on first touch. Without this, out-of-band scenarios become guesswork.

Depends on the snapshot format from 1.5 and nothing else, so it can be built early and cheaply.

### 1.7.10 CLI and CI wiring

```
godot --headless --script tools/scenario_harness.gd -- --all --out runs/scn-<sha>/
godot --headless --script tools/scenario_harness.gd -- --id shot_12m_unmarked --trials 500
godot --headless --script tools/scenario_harness.gd -- --layer 3 --compare runs/scn-baseline/
```

`--layer N` expands to every scenario whose owner layer is N, via the registry's `layer` metadata — the tight loop while tuning. `--mechanic KICK` is the finer version: every scenario that pins `KICK` real, which is what you actually want open while editing the kick model. Full catalogue runs on every push; exit non-zero on any `FAIL`, and on `UNDERPOWERED` too, since an unresolvable band is a broken test rather than a soft warning.

`--compare` diffs against a stored run using paired trial seeds, reporting per-outcome deltas with paired CIs. This is where the 1.6 methodology pays off most: scenario trials are short, so world states stay tightly aligned between runs and pairing retains nearly its full power even for large model changes.

## Open questions raised at this level

- Attribute sweeps: separate scenario type, or a `sweep` field on the existing spec?
- Where do band sources live — inline in the JSON with a citation field, or a separate `bands/` directory keyed by scenario id?
