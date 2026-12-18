# di.eodtime

End-of-day time management for kdb+ tickerplant processes. Resolves the current trading date in a configurable roll timezone, calculates the next EOD roll timestamp in UTC, and computes a daily UTC offset used to timestamp incoming data.

---

## Features

- Compute the current trading date in a configurable roll timezone, handling DST transitions
- Calculate the UTC timestamp of the next EOD roll from any given UTC timestamp, with support for non-midnight roll times via `rolltimeoffset`
- Compute a live UTC offset for a configurable data timezone, refreshable after each roll to capture DST changes
- Store and expose the current trading date, next roll timestamp, and daily adjustment offset as inspectable module state
- State setters allow tickerplant and segmented tickerplant processes to advance state after a roll without re-initialising
- `"GMT"`, `"UTC"`, and `"Etc/GMT"` are handled as zero-offset shortcuts without a timezone lookup - the module works out of the box with TorQ defaults

---

## Dependencies

| Dependency | Key | Required | Description |
|---|---|---|---|
| logger | `` `log `` | yes | `info` - binary `{[c;m]}` where `c` is a symbol context and `m` is a string. `warn` and `error` are accepted if present but never called by this module |

**Hard dependency:** `di.tz` - loaded automatically when the module is imported.

The `log` dependency must be passed to `init` inside the `configs` dict keyed on `` `log ``. The module throws immediately if `log` is absent or `info` is missing. `warn` and `error` are optional, but the dict passed in must already match the binary `{[c;m]}` contract - the module does not detect or adapt other shapes (e.g. a raw `kx.log` instance, which is monadic). If you want to use `kx.log`, load it and write your own `{[c;m]}` wrapper around it before passing it in.

Configuration keys `rolltimezone`, `datatimezone`, and `rolltimeoffset` are all optional - omit any or all of them and the module falls back to sensible defaults (GMT timezone, midnight roll). See Initialisation for full details.

---

## Initialisation

`init[deps]` takes a single dictionary combining the `log` dependency with any configuration overrides.

| Key | Required | Description |
|---|---|---|
| `` `log `` | yes | Log dep - at minimum `info` function `{[c;m]}` |
| `` `rolltimezone `` | no | Timezone for EOD roll scheduling. Default: `` `$"GMT" `` |
| `` `datatimezone `` | no | Timezone for stamping incoming data. Default: `` `$"GMT" `` |
| `` `rolltimeoffset `` | no | Offset from midnight for the EOD roll (e.g. `0D17:00:00.000` for a 5pm roll, or `-0D07:00:00` for the same 5pm roll labelled with the next day's date, the FX trade date; see `getpartition`). Default: `0D` |

`init` must be called before any other function. It computes the initial values of `d`, `nextroll`, and `dailyadj`. Calling getters before `init` returns uninitialised defaults (`0Nd`, `0Wp`, `0D`) which will produce wrong results in downstream processes.

Timezone values should be standard identifiers in `"Region/City"` format (e.g. `"Europe/London"`, `"America/New_York"`). `"GMT"`, `"UTC"`, and `"Etc/GMT"` are zero-offset shortcuts handled directly without a `di.tz` lookup. Note: `"Etc/UTC"` is valid and passed through to `di.tz` normally.

---

## Exported Functions

### `init[deps]`
Initialise the module. Validates the log dependency, applies config, and computes initial values of `d`, `nextroll`, and `dailyadj`.
```q
eodtime.init[`log`rolltimezone`datatimezone`rolltimeoffset!(logdep;`$"Europe/London";`$"GMT";0D)]
/ or with defaults only:
eodtime.init[enlist[`log]!enlist logdep]
```

### `getd[]`
Return the current trading date in the roll timezone.
```q
eodtime.getd[]
/ 2025.06.01
```

### `getnextroll[]`
Return the UTC timestamp of the next scheduled EOD roll.
```q
eodtime.getnextroll[]
/ 2025.06.02D00:00:00.000000000
```

### `getdailyadj[]`
Return the **cached** UTC offset for the data timezone - the value stored at the last `init` or `setdailyadj` call.
```q
eodtime.getdailyadj[]
/ 0D01:00:00.000000000
```

### `getrolltimezone[]` / `getdatatimezone[]` / `getrolltimeoffset[]`
Return the settings `init` applied: the roll timezone, the data timezone and the roll offset. Legacy callers read
these as `.eodtime.rolltimezone`, `.eodtime.datatimezone` and `.eodtime.rolltimeoffset` (e.g. TorQ's
`dataaccessutils.q:11`, which fills them into its table properties).
```q
eodtime.getrolltimezone[]
/ `Europe/London
```

### `getdailyadjustment[]`
**Recompute** the UTC offset for the data timezone at the current time. Call after an EOD roll to get a fresh offset - important when the data timezone observes DST.
```q
eodtime.getdailyadjustment[]
/ 0D01:00:00.000000000
```

### `getroll[p]`
Compute the UTC timestamp of the next EOD roll after UTC timestamp `p`. Returns today's roll time if the roll has not yet passed; tomorrow's if it has.

`getroll` can be wrong around a clock change, because it combines a UTC date with a roll time worked out from the offset at `p` (or at `p+1D` once today's roll has passed). The error is usually an hour, but can be about a day when the change moves the roll across midnight UTC:
- `rolltimezone` America/New_York, `rolltimeoffset` -0D07:00: `getroll[2026.03.08D03:00]` gives 2026.03.08D22:00, not 2026.03.08D21:00.
- `rolltimezone` Europe/London, `rolltimeoffset` 0D: `getroll[2026.03.29D00:30]` gives 2026.03.30D23:00, not 2026.03.29D23:00.

For the start of a given partition, use `getpartitionstart`, which returns a time on the data clock (UTC only if `datatimezone` is UTC-equivalent).
```q
eodtime.getroll[.z.p]
/ 2025.06.02D00:00:00.000000000
```

### `getday[p]`
Compute the trading date in the roll timezone for UTC timestamp `p`, applying the zone's UTC offset at `p` (so it follows DST) and then `rolltimeoffset`.
```q
/ rolltimezone Europe/London, rolltimeoffset 0D
eodtime.getday[2025.07.01D23:30:00.000000000]
/ 2025.07.02
```

### `getpartition[t]` / `getpartitionstart[d]`
Partitions as the tickerplant rolls them, for a reader such as di.dataaccess and the gateway. Times are on the data
clock (local in the data timezone, as the tickerplant stamps them).
- `getpartition[t]`: the partition a time falls in (`getday` of the time in UTC), as TorQ's `.eodtime.getday`.
- `getpartitionstart[d]`: the time partition `d` starts, `rolltimeoffset` on `d` in the roll timezone. Partition `d`
  covers `getpartitionstart d` up to `getpartitionstart d+1`.

GMT at midnight gives calendar days and `` `timestamp$d ``. They convert with the data timezone's offset at each
time, where the tickerplant stamps with `dailyadj`, refreshed at the roll: on a day the clocks change, a row within an
hour of the roll can fall in the neighbouring partition.
```q
eodtime.getpartition 2026.12.10D01:00 2026.12.10D04:00   / rolling at 03:12 gmt
/ 2026.12.09 2026.12.10
eodtime.getpartitionstart 2026.01.10 2026.07.10          / rolling at 17:00 America/New_York
/ 2026.01.10D22:00:00.000000000 2026.07.10D21:00:00.000000000
```

**A non-midnight roll and the date a day is labelled with.** Partition `d` starts at `rolltimeoffset` on `d`, so the
sign of the offset decides which date a session gets. With `America/New_York`, `0D17:00:00` and `-0D07:00:00` both
roll at 17:00 New York (22:00 UTC in winter, 21:00 in summer):

- `0D17:00:00` labels a day by the date it **starts**: the session from 17:00 on the 10th is partition the 10th.
- `-0D07:00:00` (17:00 the day before) labels it by the date it **ends**: the session from 17:00 on the 10th is
  partition the 11th. This is the FX trade date, where 17:00 New York starts the next trade date.

```q
/ rolltimezone America/New_York, rolltimeoffset -0D07:00:00: the FX trade date
eodtime.getroll 2026.12.10D12:00
/ 2026.12.10D22:00:00.000000000
eodtime.getpartition 2026.12.10D21:59 2026.12.10D22:01   / a minute either side of the roll
/ 2026.12.10 2026.12.11
eodtime.getpartitionstart 2026.12.11
/ 2026.12.10D22:00:00.000000000
```

With `0D17:00:00` the same calls give `2026.12.10D22:00`, `2026.12.09 2026.12.10` and `2026.12.11D22:00`. In a TorqX
`.toml` settings file the offset is a string: `rolltimeoffset = "-0D07:00:00"`.

### `setnextroll[x]`
Update the stored next roll timestamp. Called by the tickerplant after completing an EOD roll.
```q
eodtime.setnextroll eodtime.getroll[.z.p]
```

### `setdailyadj[x]`
Update the stored daily adjustment offset. Called by the tickerplant after an EOD roll to refresh the offset for the new day.
```q
eodtime.setdailyadj eodtime.getdailyadjustment[]
```

### `setd[x]`
Update the stored trading date. Called by the segmented tickerplant to advance the date after an EOD roll.
```q
eodtime.setd[1+eodtime.getd[]]
```

---

## Usage Example

```q
/ log dep must already match the binary {[c;m]} contract - write your own, or use di.util.log:
/   logging:use`di.util.log
/   eodtime.init[logging.logdict]
logdep:`info`warn`error!({[c;m]};{[c;m]};{[c;m]})

/ load and initialise for a London-based system rolling at midnight
eodtime:use`di.eodtime
eodtime.init[`log`rolltimezone`datatimezone`rolltimeoffset!(logdep;`$"Europe/London";`$"GMT";0D)]

/ check current state
eodtime.getd[]           / today's trading date in London time
eodtime.getnextroll[]    / next midnight UTC (23:00 UTC in summer)
eodtime.getdailyadj[]    / current UTC offset for data timestamping

/ at EOD roll - tickerplant advances state
eodtime.setnextroll eodtime.getroll[.z.p];
eodtime.setdailyadj eodtime.getdailyadjustment[];

/ at EOD roll - segmented tickerplant advances date
eodtime.setd[1+eodtime.getd[]]
```

---

## Running Tests

```q
k4unit:use`di.k4unit
k4unit.moduletest`di.eodtime
```

The test suite injects a no-op mock logger and a capturing logger that records `(level;msg)` pairs for assertion. It covers: dependency validation (non-dict deps throws; missing `log` key throws; non-dict log value throws; missing `info` key throws; `info`-only log dict succeeds); config defaults and overrides; `getroll` with GMT and non-GMT roll timezones including DST transitions (London winter vs summer, and an overnight DST-transition rollover); `getday` with a roll offset and across London winter and summer; `getdailyadjustment` with UTC shortcuts and DST-aware timezones; state setters (`setnextroll`, `setdailyadj`, `setd`) and their corresponding getters; and a six-level log dict (matching `di.util.log`'s `logdict` shape) accepted as-is by `init`.

---

## Notes

- `rolltimeoffset` adjusts the roll time from midnight - e.g. `0D17:00:00.000` produces a 5pm local roll. A negative offset rolls the evening before: `-0D07:00:00` is the same 5pm roll, but labels each day with the date it ends (the FX trade date) rather than the date it starts (see `getpartition`)
- `getdailyadj` returns the cached offset; `getdailyadjustment` recomputes it live. Always call `getdailyadjustment` after an EOD roll rather than relying on the cached value
- `"GMT"`, `"UTC"`, and `"Etc/GMT"` are zero-offset shortcuts not passed to `di.tz`. `"Etc/UTC"` is valid and passes through normally
- Only `info` is required in the log dep - `warn` and `error` are accepted if present but never called by this module. The dep must already match the binary `{[c;m]}` contract; the module does not adapt other shapes
- Don't set `rolltimeoffset` to a time the clocks skip or repeat in `rolltimezone` (London 01:00-02:00, New York 01:00-03:00): on those two days `getpartitionstart` can be an hour off the roll `getpartition` uses. TorQ has the same edge.
