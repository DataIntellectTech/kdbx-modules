# di.torq.checks

TorQ's ready-made report checks, ported from `TorQ/code/common/monitoringchecks.q`. `di.torq` publishes
them at root as `.checks.*` on every process, so a reporter csv query such as
`.checks.memorycheck[2000000000]` runs on the process it targets. They are published before app code
loads, so an app can override any of them by redefining it. See `di/torq/proc/reporter/reporter.md`.

Each check returns `([]messages)`: no rows when it passes, one html message when it fails, which the
reporter's `emailalert` sends.

## Dependencies

None. A library with no state, so it has no `init`.

## Exports

| function | fails when |
|---|---|
| `tablecount[tablelist;period;currenttime;timecol;required]` | a table has fewer than `required` rows whose `timecol` is within `period` of `currenttime` |
| `hdbdatecheck[date;tablelist]` | a loaded table in `tablelist` has no rows for `date`; `tablelist` must be a list, as in TorQ |
| `memorycheck[size]` | heap plus symbol memory (`.Q.w[]`) is over `size` bytes |
| `symwcheck[size]` | symbol memory is over `size` bytes |
| `slowsubscriber[messagesize]` | a subscriber has more than `messagesize` bytes queued (`.z.W`) |
| `version` | module version |

## Differences from TorQ

- One row per message; TorQ's returned one row per character, as it built each message with `,:` on an
  empty list.
- `hdbdatecheck` names the empty tables correctly when some in `tablelist` are not loaded; TorQ indexed
  the unfiltered list.
- The time in a message is always labelled GMT; TorqX has no process-wide local time setting.
- Messages are built in locals, not in a global `.checks.errs`.

## Example

```q
/ in the reporter csv
memory|.checks.memorycheck[2000000000]|emailalert[0D00:30;"ops@example.com"]||raze|rdb|rdb1|09:00|17:00|00:05|0D00:00:10|1 2 3 4 5
```
