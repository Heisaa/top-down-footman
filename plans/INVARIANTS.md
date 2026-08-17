# INVARIANTS

Read this at the start of every session, before writing code in `sim/`.

These are not style preferences. Each one is load-bearing for something the plan depends on, and **each is easy to violate with a change that looks locally correct**. That is why they are collected here rather than left scattered across `level-1.md`, `level-2.md` and `level-3.md`.

If a task seems to require breaking one of these, that is a signal to stop and raise it — not to break it. Every one of them has survived a deliberate decision, and several have already been re-derived after being questioned.

---

## 1. The ball is a free physical body

**Never** add an `owner`, `carrier`, `possessed_by` or equivalent field to `BallState`.
**Never** write to `ball.position` outside the integrator in `sim/mechanics/ball/`.

Players influence the ball **only** by applying impulses at contact. This holds for stub implementations too: a stub may compute an outcome and solve backwards for an impulse that produces it (outcome-first stubbing, 2.2), but it may not teleport the ball to the outcome.

Possession is a **derived read-only query** — last deliberate toucher plus reachability. It is never an authority over ball position.

*Why:* the entire feel of the simulation rests on this. Deflections, loose balls, tackles dislodging the ball to a third player, and interceptions of a dribbler's push touch are all emergent consequences. Re-gluing the ball silently deletes them.

*Fallback if this genuinely fails:* the capped carrier bias in 3.10 — and only that, only logged in the trade register, and only after strike windows and off-ball spacing have both been tried.

## 2. Determinism

Same seed → identical match, byte-for-byte, on the same binary and platform.

- **Never** call global `randf()` / `randi()` / `randi_range()`. Use `RngBank.stream(Stream.X)` (1.3).
- **Never** iterate an unordered collection where the order affects state. Ordered arrays only, sorted by player index where a tiebreak is needed.
- **Never** read engine `delta`, `Time`, `OS`, `Engine.get_frames_drawn()` or anything wall-clock inside `sim/`.
- Simultaneous ball contacts resolve by **earliest time-of-impact from the swept test**, then player index (4.8) — never by iteration order.

*Why:* replay, paired-seed comparison and the divergence bisect all die without it, and they are the project's only defence against "did my change work, or did I just get a different match?"

## 3. Per-subsystem RNG streams

One generator per subsystem, seeded from `hash(match_seed, stream_id)`. **Never** share a stream between subsystems, and never add a draw to an existing stream where a new one belongs.

*Why:* with a shared stream, adding one die roll to the kick model reshuffles every downstream duel and referee decision, and paired comparison degrades to noise.

## 4. The game clock is display-only

The sim runs in real seconds: 720 s, 43,200 base ticks. The 90-minute clock is a ×7.5 multiplier computed for display.

**Never** read a game-clock value inside `sim/`. Substitution windows, phase timings and stamina curves are all expressed in **ticks**.

*Why:* if the ×7.5 leaks into simulation code, play speeds up — which is the exact thing this project exists to avoid.

## 5. Fixed 22-player array

`WorldState.players` is always length 22. Partial worlds (scenario tests) set `active = false` and park players at `y = -100`; they never shorten the array.

All iteration goes through `WorldState.active_ids`. **Never** branch on roster size.

*Why:* the alternative pushes null checks and length branches into every system forever, and a full match stops being just the case where all 22 are active.

## 6. Stubs are permanent

Every mechanic keeps both implementations behind a shared interface, for the life of the project. **Never** delete a stub because the real version works.

Pinning is **per mechanic**, not per layer. Mechanics declare `requires` in `sim/core/mechanics.gd`, and a pinning that violates the prerequisite closure is rejected at load.

*Why:* isolating one mechanic requires stubbing everything downstream of it. Deleting stubs deletes the ability to answer which layer a problem is in. CI runs a full all-stub match every commit specifically to stop them rotting.

## 7. Physics constants are real; only style is tuned

Ball mass 0.43 kg, radius 0.11 m, `C_d ≈ 0.25`, `C_rr ≈ 0.10`, restitution ≈ 0.6 on grass, top speed 7.5–9.5 m/s, lateral acceleration cap ~5 m/s².

**Never** tune a physical constant to hit a match statistic. Compression is achieved through dead time, space and directness (9.1) — not by making the ball or players unphysical.

*One sanctioned exception, added when items 1–5 were measured:* `compression.conversion_inflation` (L2 9.1) scales shot direction error and goalkeeper coverage to hit the goal target. It is **not** a physical constant — the ball, the pitch and the speeds are untouched — and it is one named dial in one place, defaulting to 1.0 so every scenario measures the real model. Anything that behaves like it but is *not* it (a shot coefficient nudged to raise goals, a keeper reach quietly trimmed) is still a violation of this rule.

## 8. Tune only against the mechanic's own scenario, at its own pinning

Intermediate pinnings produce **predictable, temporary bias**. Real `KICK` with stubbed `FIRST_TOUCH` reads pass completion high. Real `TACKLE` with stubbed `FOUL` reads turnovers high. Goals sit ~28% low until set pieces land (8.8).

**Never** adjust a model to correct a number a downstream stub is distorting. Read full-match metrics at every step; act on them only when the layer is whole.

## 9. Belief fitting stays one-directional

Agent belief tables (6.2) are fitted **only** from scenarios flagged `belief_source: true`, which may pin nothing above layer 4.

The xT value grid (6.4) is genuinely circular and is handled as a bounded outer loop: frozen during an item's work, refit only at item boundaries.

*Why:* fitting from agent-dependent scenarios has no guaranteed fixed point. A value grid that moves while you tune makes every measurement chase itself.

## 10. Output-changing optimisations need a neutrality test

Caching a per-tick value is free. Anything that changes results — position quantisation, harder option pre-filters, decision LOD, lower option caps — requires a paired `gate` batch showing no `preserved` metric moves beyond its confidence interval (1.6).

These ship as **disabled config flags from the start**, so adopting one later is a config change rather than a refactor.

`Reach` quantisation is the exception: it is part of the *definition* of `Reach` from day one, so its cache is a true implementation detail.

## 11. The view never writes to the sim

`sim/` has no dependency on any presentation code. No root motion — animation is driven by simulated velocity and stride phase, never the reverse.

*Why:* root motion would make animation an input to movement, inverting the dependency the entire plan rests on.

## 12. Attributes must have a declared consumer

Every attribute in `Attributes.A` appears in `CONSUMERS` against at least one mechanic, and every mechanic reading an attribute is listed there. CI enforces both directions.

**Never** add an attribute "for later", and never introduce a general skill multiplier as a substitute for a modelled parameter.

---

## When an invariant seems to block the task

Say so, and stop. Do not:

- add a field that shadows a forbidden one (`ball.last_controller` used as ownership is a violation of #1)
- add a "temporary" position write intending to remove it later
- widen an interface so a view or tactics layer can reach into sim state
- silence a CI check

The plan expects to be wrong sometimes. When implementation reveals a genuine error, **fix the plan upward first** — edit the affected level file, check whether the change ripples further up, then resume. Never leave the plan and the code disagreeing.
