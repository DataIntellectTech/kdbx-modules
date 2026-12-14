# di.torq.proc.segmentedtp

A segmented tickerplant. It stamps and logs incoming updates, per table and per period, and publishes them to
subscribers, filtered or not, immediately or in batches. With `sctpchainedtp` on, it runs as a chained segmented
tickerplant: it subscribes to another one and republishes what it receives.

## Files

`init.q` loads, in order: `stpps.q` (`.stpps.upd`/`.stpps.zts`), `sctp.q` (`.sctp`, the chained mode), `stplog.q`
(`.stplg`, logging and batching), `stpmeta.q` (`.stpm`, log metadata) and `segmentedtp.q` (the process and `init`).

## Surface

| Name | What |
|---|---|
| `tptype` | `` `segmented `` |
| `tablelist[]` | the published tables (`.stpps.t`) |
| `subdetails[tabs;instruments]` | subscribes the caller; returns `schemalist`, `logfilelist`, `rowcounts`, `date`, `logdir` |
| `.u.upd[t;x]` | the update entry point; `x` is a list of columns without `time` |
| `upd[t;x]` | chained: a table from the upstream, passed to `.u.upd` |
| `endofday[date;data]` / `endofperiod[cur;next;data]` | chained: set at root by `.sctp.init` |
| `currlog` / `loghandles` | open logs per table, and a view of their handles |
| `.stplg.*` | settings, `init`, `upd`/`zts` per batch mode, `replaylog`, `openlog`, `closelog`, `rolllog`, `endofday`, `endofperiod`, `checkends` |
| `.sctp.*` | settings, `subscribe`, `init` |
| `.stpm.metatable` | one row per opened log: `seq`, `logname`, `start`, `end`, `tbls`, `msgcount`, `schema`; saved as `stpmeta` in the log directory |

Subscribers get `(`upd;t;x)`, `(`endofperiod;cur;next;data)` and `(`endofday;date;data)`, where `data` is
`proctype`, `procname`, `tables` and `p`.

## Settings

Every `stplg<key>` and `sctp<key>` setting and `createlogs` is required in `config`; the module keeps no defaults of
its own, and `di/torq/settings/segmentedtp.q` declares them all. `stplg<key>` settings are set onto `.stplg.<key>`:

| Key | Default |
|---|---|
| `multilog` | `` `tabperiod `` — `tabperiod`, `periodic`, `tabular`, `singular` or `custom` |
| `multilogperiod` | `0D01` |
| `errmode` | `1b` — failed updates go to an error log |
| `batchmode` | `` `defaultbatch `` — `immediate`, `defaultbatch` or `memorybatch` |
| `replayperiod` | `` `day `` — `day` or `period` |
| `customcsv` | `"appconfig/stpcustom.csv"` — `table,mode` csv for `custom`; a relative path is under `TORQXAPPHOME`; unreadable fails `init` |
| `kdbtplog` | `KDBTPLOG` — the log root; logs go in `<kdbtplog>/<procname>_<date>`; optional |
| `errorlogname` | `` `segmentederrorlogfile `` |

`sctp<key>` settings are set onto `.sctp.<key>`: `chainedtp` (`0b`), `loggingmode` (`` `none ``: `none`, `create` or
`parent`), `tickerplantname` (`` `stp1 ``), `tpconnsleep` (`10`), `tpcheckcycles` (`0W`), `subscribeto` and
`subscribesyms` (`` ` ``), `replay` (`0b`), `schema` (`1b`). `loggingmode`, `tickerplantname`, `subscribeto` and
`subscribesyms` also take strings, so they can live in a `.toml` file as quoted keys (`"sctpchainedtp" = true`).

Any of them can be given on the command line as `-stplg<key>`, `-sctp<key>` or `-createlogs`; an app sets only the
keys it overrides.

Flat, passed to di.eodtime's `init` as in di.torq.proc.tickerplant: `rolltimezone`, `datatimezone`, `rolltimeoffset`.
Timezone strings become symbols and a `rolltimeoffset` string or number of seconds becomes a timespan; an unconvertible
offset errors at init. An `[eodtime]` section is not read and logs a warning.

Set them in the app's default tier (TorqX `appconfig/settings/default.toml`), as TorQ keeps them in its `default.q`:
a chained STP runs its own di.eodtime and doesn't read its upstream's procname file, so with the roll only in, say,
`stp1.toml`, it has a different trading date from its upstream.

Flat: `schemafile` (required unless chained), `createlogs` (`1b`, required).

## init[config;deps]

Requires `log`, `timer` and `handlers`. It:

1. initialises di.subscriptions, di.pubsub and di.eodtime, and registers `.stpps.closesub` on `.z.pc`;
2. applies the settings; `singular` and `tabular` set `multilogperiod` to `1D`; `custom` loads `customcsv`;
   `parent` makes `replaylog` ask the upstream;
3. registers a `.z.pc` observer (chained: exit 1 when the upstream closes) and a `.z.exit` observer (flush
   `memorybatch`, close the logs);
4. sets `.u.upd` from `batchmode` and adds the `stpzts` timer job (the batch timer and the end checks, every
   `-t` milliseconds from the q command line, or every second without `-t`, as TorQ's `.z.ts`);
5. chained: waits for the upstream and subscribes; otherwise loads `schemafile`;
6. strips attributes from the published tables and opens the logs.

Under di.torq, `generateschemas` is queued with `.proc.addinitlist`, so it runs again after di.torq's
`.ps.initialise[]` and the published tables stay the schema tables.

## Behaviour to know

- End of period and end of day are checked on each update and each timer tick.
- To force an end of day, e.g. in a test, run on the tickerplant
  ``(use`di.eodtime)[`setnextroll] .z.p; .stplg.getnextendUTC[]``; the roll runs on the next update or timer tick.
  `setnextroll` alone does nothing until the next end of period, as the tick checks `.stplg.nextendUTC`. A forced
  roll moves the tickerplant to the next date before the clock does; a restart before the scheduled roll goes back
  to the clock's date, so subscribers replay that date's logs again.
- If the next period or roll is already past, or more than a day has gone by, the tick stops
  (`.stplg.stopped`) and the check signals; other timer jobs keep running. Any other error in the tick is retried
  on the next tick.
- Server tracking stays on (TorQ's STP turns it off), so the process can register with discovery. Heartbeats are
  off and query logging is off unless `[querylog]` is enabled, as in TorQ's STP.
- Only the published tables are logged: `heartbeat` (which `di.torq` adds after init), `logmsg` and `svrstoload` get
  no log, including after a day roll.
- Slow subscribers are cut off by `di.subcut` (TorQ's `.subcut`), which `di.torq` wires on every process; it is
  on by default for `segmentedchainedtp` (`di/torq/settings/segmentedchainedtp.q`) and off for `segmentedtp`, as in TorQ.
- The first logs of a day have `seq` 0, and each period roll adds 1.
- After an end of period, `currperiod` becomes the old `nextperiod`.
- `period` replay returns `distinct` count and log pairs for the tables asked for; `day` replay returns every log of
  the day, closed ones with count `0W`.
- In `custom` mode a table missing from the csv is not logged.
- Chained without `create`, `loghandles` becomes a dictionary of `::`, and `.z.exit` leaves the logs alone.
- The `.z.exit` flush runs only in `memorybatch`.
- A roll runs the batch mode's timer step first, so buffered rows are logged and counted before they are published. An
  update that triggers a roll goes to the new log. TorQ's STP differs: its roll publishes these rows without the timer
  step.
- `subdetails` and `.stplg.replaylog` take a list of tables.

## Testing

```q
k4unit:use`di.k4unit
k4unit.moduletest`di.torq.proc.segmentedtp
```

`test.q`/`test.csv` start seven peers: `defaultbatch` with `tabperiod`, `immediate` with `singular`, `memorybatch`
with `tabular`, `memorybatch` with `tabperiod`, and three chained peers on the first (`create`, `parent`, and
`memorybatch` with `create`). The test process subscribes through
`.sub.subscribe`. The tests cover the settings, the handshake, each batch mode and log naming, error mode, sym and
filtered subscriptions, both replay periods, end of period, end of day (including through the chained peer), `memorybatch`
rolls through an update and through the chained peer, `defaultbatch` rolls through an update, the `.z.exit` flush and the
chained exit when the upstream is lost.
