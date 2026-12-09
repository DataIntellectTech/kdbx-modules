# di.datareplay

Turns historical data for a time window into a time-ordered `([] time; msg)` table of tickerplant-style `` (`upd;table;rows) `` messages, optionally interleaved with timer calls, querying locally or an HDB over IPC. Replaying the messages against a subscriber (an RDB, a WDB, a CEP engine) tests or debugs it against a known, repeatable dataset. Extracted from TorQ's `code/common/datareplay.q`.

---

## Features

- Build a replayable stream of `` (`upd;table;rows) `` messages from one or more tables over a timestamp window, sorted by time
- One message per distinct timestamp by default, or rows bucketed into fixed intervals with `replayinterval`
- Optional timer messages `(timerfunc;time)` at a fixed interval, interleaved with the data so time-driven logic (e.g. `.z.ts`) fires as it would live
- Filter by `syms` and by any extra where clauses in functional form; replay from any time column via `tc`
- Query the local process or a remote HDB via handle `h` - the remote process needs the tables, not this module
- Missing parameters and failed queries are logged through the injected logger and signalled as `di.datareplay: <ctx>: <message>`
- No config and no hard module dependencies - logging is injected via `init`, everything else is a key of the `params` dict

---

## Dependencies

| Dependency | Key | Required | Description |
|---|---|---|---|
| logger | `` `log `` | yes | `info`, `warn`, `error` - each binary `{[c;m]}` where `c` is a symbol context and `m` is a string. `warn` is required by the contract but never called by this module |

**Hard dependency:** none - the module `use`s no other modules, so it has no `deps.toml`.

The `log` dependency must be passed to `init` inside the `deps` dict keyed on `` `log ``. The module throws immediately if `deps` is not a dict, `log` is absent or not a dict, or any of `info`/`warn`/`error` is missing. There is no default logger and no silent fallback. The dict must already match the binary `{[c;m]}` contract - the module does not detect or adapt other shapes. `di.util.log`'s `logdict` is a ready-made example.

The original TorQ file called only `.lg.e`; it used no timer (`.timer.*`) or config (`@[value;...]`) dependencies, so none are injected. Its "timer" support only builds timer *messages* as data.

---

## Initialisation

`init[deps]` takes a single dictionary holding the injected dependencies. There are no configuration keys - every option is per call, in the `params` dict passed to `tablestodatastream`.

| Key | Required | Description |
|---|---|---|
| `` `log `` | yes | Log dep - `info`, `warn`, `error` functions each `{[c;m]}` |

Extra keys in `deps` and in the `log` dict are accepted and ignored. `init` may be called again to swap the logger; a failed call leaves the previous logger in place. `tablestodatastream` throws `di.datareplay: call init first` until `init` has succeeded.

```q
dr:use`di.datareplay
logging:use`di.util.log
dr.init[logging.logdict]
```

---

## Exported Functions

### `init[deps]`
Initialise the module. Validates the log dependency, stores `info`/`warn`/`error` and logs `di.datareplay initialised` at `info`.
```q
dr.init[logging.logdict]
/ or with your own functions:
dr.init[enlist[`log]!enlist `info`warn`error!(myinfo;mywarn;myerror)]
```

### `version`
The module version string, read from the `VERSION` file.
```q
dr.version
/ "0.1.0"
```

### `tablestodatastream[params]`
Query each table in `params[`tabs]` over the `sts`-`ets` window and return `([] time; msg)` sorted by `time`.

| Key | Required | Default | Description |
|---|---|---|---|
| `` `tabs `` | yes | - | table name or list of table names |
| `` `sts `` | yes | - | start timestamp |
| `` `ets `` | yes | - | end timestamp |
| `` `syms `` | no | all | sym or list of syms to include |
| `` `where `` | no | none | list of extra where clauses in functional form - see [Building where clauses](#building-where-clauses) |
| `` `h `` | no | `0` (self) | handle to the process holding the data |
| `` `replayinterval `` | no | none | bucket size (timespan); none gives one message per distinct timestamp |
| `` `timer `` | no | `0b` | interleave timer messages |
| `` `timerinterval `` | no | `0D00:00:10` | timer message interval (timespan); used only when `timer` is `1b` |
| `` `tc `` | no | `` `time `` | time column name |
| `` `timerfunc `` | no | `` `.z.ts `` | function called by timer messages |

```q
ds:dr.tablestodatastream `tabs`sts`ets!(`trade;2014.04.21D09:00;2014.04.21D09:30)
/ time                          msg
/ ---------------------------------------------------------------------
/ 2014.04.21D09:00:00.000000000 `upd `trade +`time`sym`size!(2014.04..
/ 2014.04.21D09:05:00.000000000 `upd `trade +`time`sym`size!(,2014.0..
/ 2014.04.21D09:20:00.000000000 `upd `trade +`time`sym`size!(,2014.0..
```

**Messages.**

| Message | Shape | Time |
|---|---|---|
| data | `` (`upd;tablename;rows) `` - `rows` is a table of the source rows with the `date` column removed | see below |
| timer | `(timerfunc;time)` | `sts`, `sts+timerinterval`, ... |

- Without `replayinterval`, there is one data message per distinct value of `tc`, timed at that value.
- With `replayinterval` `p`, buckets are closed on the right - `(sts;sts+p]`, `(sts+p;sts+2p]`, ... - and rows exactly at `sts` form a message of their own. Each message is timed at its first row, not at the bucket boundary, and empty buckets produce no message.
- Timers start at `sts` and ignore `replayinterval`. As in TorQ, the last timer can fall after `ets` (25 minute timers from 09:00 to 10:00 end at 10:15).
- At equal times, data messages sort before timer messages, and data messages from different tables keep the order of `tabs` - with `` `trade`quote `` a trade and a quote at the same time replay trade first.
- Each table in `tabs` is queried separately, so a table listed twice is replayed twice. With `timer` set, `tabs` may be empty to get just the timer messages.
- The subscriber's `upd` receives `rows` exactly as stored, minus `date`, so its table must have the same columns in the same order. This is normally true of a TorQ RDB fed by the same schema.

**Source tables** need a `date` column (an HDB's partition column, or an ordinary column in an in-memory table) and the `tc` column. A `sym` column is needed only when `syms` is passed. The query is sent to `h` as a parse tree:

```q
/ select from tn where date within `date$(sts;ets), sym in syms, <where>, tc within (sts;ets)
```

The `date` filter is taken from `sts` and `ets` by casting them to dates. If the HDB's date partitions do not line up with the `tc` timestamps - for example partitions by local trading date with `tc` in UTC - rows near midnight can sit in a partition outside `` `date$(sts;ets) `` and are silently left out. Widen the window or check the partitioning when replaying across midnight.

#### Building where clauses

`where` takes the where clauses of a functional select: a list of parse trees, all of which must hold. The easiest way to get them is to write the q-sql and `parse` it - the clauses are the first item of element 2:

```q
w:first parse["select from t where size>1000,src=`L"]2
/ ((>;`size;1000);(=;`src;,`L))
dr.tablestodatastream `tabs`sts`ets`where!(`trade;2014.04.21D09:00;2014.04.21D10:00;w)
```

A single clause still has to be a list of one: `` enlist(>;`size;1000) ``.

**Logging.** Progress is logged at `info`, with the function name as `ctx`:

| `ctx` | Message |
|---|---|
| `` `tablestodatastream `` | `building data stream for <tables> from <sts> to <ets>` |
| `` `tabletodatastream `` | `retrieved <n> rows from <table>`, once per table |
| `` `tablestodatastream `` | `built <n> messages` |

**Errors.** These are logged once at `error` and then signalled as `di.datareplay: <ctx>: <message>`:

| Message | Cause |
|---|---|
| `missing parameters: <keys>` | `tabs`, `sts` or `ets` is absent |
| `query failed for table <t> on handle <h>: <err>` | missing table, `tc` or `date` column, or a bad handle (`ctx` is `` `tabletodatastream ``) |

As in TorQ, parameter values are not otherwise checked: pass `sts`/`ets` as timestamps and the intervals as positive timespans. Wrong types fail with a plain q error or give an empty or wrong result.

---

## Replaying the Stream

`tablestodatastream` only builds the messages; sending them is the caller's job.

- **Locally** - `value each exec msg from ds` calls the root `upd` (and `timerfunc`) in this process.
- **To another process** - `neg[sub] each exec msg from ds` sends each message asynchronously over handle `sub`, as a tickerplant would. The subscriber needs `upd` (and `timerfunc`) defined at root. Call `neg[sub][]` afterwards to flush.
- **No pacing.** Either way the messages are replayed as fast as q can send them, not in real time. The `time` column carries the original timestamps, but nothing waits between messages, and timer messages fire back-to-back rather than on the wall clock. If the subscriber's behaviour depends on real gaps, pace the replay yourself - for example from a timer job that sends every message whose `time - sts` has elapsed since the replay started.
- **Memory.** The whole window - every table and row in it - is pulled into the calling process at once, over IPC when `h` is remote. A full day of quotes can be very large. Narrow it with `syms` and `where`, and replay long windows in chunks:

```q
/ replay a day an hour at a time; ets stops 1ns short of the next chunk so boundary rows are not sent twice
/ each chunk also ends with a timer after its ets that repeats the next chunk's first timer - drop it
replaychunk:{[sub;params;s]
  e:s+0D01-1;
  ds:dr.tablestodatastream params,`sts`ets!(s;e);
  neg[sub] each exec msg from ds where time<=e;
  };
replaychunk[sub;params] each 2014.04.21D08:00+0D01*til 9;
```

Chunked this way the messages sent are the same, in the same order, as a single call over the whole window.

---

## Usage Example

```q
/ log dep must already match the binary {[c;m]} contract - write your own, or use di.util.log
logging:use`di.util.log

dr:use`di.datareplay
dr.init[logging.logdict]

/ replay a day of trades and quotes from an HDB in 10 minute buckets, with a timer every minute
hdb:hopen`:localhost:5012
params:`tabs`sts`ets`h`replayinterval`timer`timerinterval!(`trade`quote;2014.04.21D08:00;2014.04.21D17:00;hdb;0D00:10;1b;0D00:01)
ds:dr.tablestodatastream params

/ the subscriber under test defines upd and .z.ts at root, then the stream is replayed in order
upd:{[t;x] ...}
.z.ts:{[x] ...}
value each exec msg from ds

/ or push the stream to a subscriber process over IPC
sub:hopen`:localhost:5011
neg[sub] each exec msg from ds;
neg[sub][];

/ filter to two syms and large trades only
dr.tablestodatastream `tabs`sts`ets`syms`where!(`trade;2014.04.21D09:00;2014.04.21D10:00;`AAPL`IBM;enlist(>;`size;1000))
```

---

## Running Tests

Start q with `QPATH` set to the `kdbx-modules` directory, otherwise `use` fails with `'notfound`:

```bash
cd kdbx-modules && QPATH=$PWD q
```

```q
k4unit:use`di.k4unit
k4unit.moduletest`di.datareplay
```

Run the tests in a fresh q session. `use` loads a module once per process, so if `di.datareplay` has already been initialised in the session the tests get that same instance, and "tablestodatastream fails before init" fails because `init` has already run.

126 tests, run in-process against mock tables at root - no HDB or second process needed. The suite injects two kinds of mock logger: a capturing logger that records `(level;ctx;msg)` for every call, and a second logger used to check that `init` swaps loggers. It covers: the export list and `version`; `tablestodatastream` refusing to run before `init`; dependency validation (null, symbol, table and empty `deps`; missing, null, empty or non-dict `log`; missing keys) with no log calls on rejection; extra keys accepted, re-init, and a failed re-init keeping the previous logger; missing parameters with their exact logged message; query failures (missing table, `tc` or `date` column, bad handle); the default stream, `replayinterval` bucketing (including the cases where TorQ dropped rows), `syms` and `where` filters (including clauses built with `parse`), multiple and duplicate tables, data order across tables at equal times, a custom `tc`, timers (default and custom interval and function, timer-only streams, timers past `ets`) and windows with no data; and every log call's level, `ctx`, argument types, exact message and order, that the signalled error carries the logged message, and that `warn` is never called.

---

## Notes

- Extracted from TorQ `code/common/datareplay.q`. The output is identical to TorQ's, checked side by side, except for one bug fix. The differences are:
  - **No rows are dropped with `replayinterval`.** TorQ always discarded the final bucket, assuming it was empty. When the buckets stopped short of `ets` - an `sts` not aligned to the interval, or an interval longer than the window - that bucket held data, which was silently lost (in 14 of 30 start-time/interval combinations tested; output is identical in the other 16). The module drops only empty buckets.
  - **Query failures are logged, then signalled.** TorQ logged them with `.lg.e` (under the context `` `dataloader ``), which in a running TorQ process returns instead of signalling, so the replay carried on with an empty result and failed later with an unrelated q error. The module logs through the injected `error` function with context `` `tabletodatastream `` and signals immediately.
- Errors from `init`, and from calling `tablestodatastream` before `init`, are signalled but not logged, because no logger is set yet.
- Only `init`, `tablestodatastream` and `version` are exported. The helpers TorQ exposed in `.datareplay` (`tabletodatastream`, `tabledatatodatastream`, `tableselectstatement`, `getbuckets`, `gettimers`) are internal; nothing in TorQ called them from outside the file.
- The module keeps no state beyond the injected logger, and writes nothing to root - the stream is returned to the caller. Replaying it, and defining the root `upd`/`timerfunc` it calls, is the caller's responsibility.
- `h:0` evaluates the query in the calling process, reading root tables. With a remote handle the HDB evaluates it, so the HDB needs the tables only.
