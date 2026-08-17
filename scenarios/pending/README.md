# Pending scenarios

These three entries from the L3 1.7.8 starter catalogue pin mechanics that do not
have a real implementation yet, so they would be rejected by `validate()` (which
is the point — a pinning that cannot be honoured is an error, not a silent
fallback). They live here until their owning item lands, and then move up one
directory unchanged.

| Scenario | Owner | Waiting on |
|---|---|---|
| `through_ball_channel` | 6 | `OFF_BALL`, `ON_BALL_DECISION` (item 6) |
| `penalty` | 8 | `SET_PIECE_PEN` (item 8) |
| `corner_inswing` | 8 | `SET_PIECE_CORNER` (item 8) |

Their bands, from the same sources as the rest of the catalogue:
`through_ball_channel` completion 0.50–0.62 (est.), `penalty` goal 0.75–0.79
(data), `corner_inswing` goal 0.020–0.035 (data).
