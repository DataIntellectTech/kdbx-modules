# di.torq.proc.rdb

The real-time database: subscribe to a tickerplant, replay the day's log to recover
intraday state, accumulate live updates in memory, and at end of day write each table to
the HDB, clear it, and tell the HDB(s) to reload.

Ported from the **critical path** of `TorQ/code/processes/rdb.q`. The scope is deliberately
narrow (see the Chesterton's-Fence audit of rdb.q): subscribe → replay → accumulate →
savedown → HDB reload, and nothing else yet.

## Dependencies

- **Injected** (from di.torq): `log`, `timer`, `handlers`.
- **Hard** (`use`-imported): `di.torq.servers` (connect to TP + HDB), `di.subscriptions`
  (subscribe + replay), `di.dbwrite` (savedown/sort/attr/gc), `di.tplogmgr` (via
  di.subscriptions, for replay).

`di.dbwrite` takes the injected **binary** `di.util.log` dep (`log[`info][`ctx;"msg"]`) directly —
it uses the same contract, so no adapter is needed. (It previously wanted a monadic kx.log-style
logger and di.torq.proc.rdb bridged it; that adapter was removed when dbwrite was re-synced from
`main`.) No kx.log install is required.

## Config

```toml
tickerplanttypes = "tickerplant"   # proctype(s) to subscribe to
hdbtypes = "hdb"                   # proctype(s) to write to / reload at EOD
hdbdir = "hdb"                     # HDB root (relative to TORQXDATAHOME, or absolute)
replaylog = true                   # replay the tp log on startup
tpwaittimeout = 30000              # ms to block waiting for the tickerplant
reloadenabled = false             # false (default): save+clear own tables at EOD (standalone).
                                  # true: a wdb owns the writedown - defer to its reload[] call.
# subscribeto / subscribesyms omitted -> all tables, all syms
# ignorelist omitted -> `heartbeat`logmsg (not saved at EOD)
# sortcsv (optional) -> di.dbwrite sort/attribute config; else dbwrite's default (sym then time, p# on sym)
# savedownmanipulation (optional, .q settings) -> table!function applied before each table is saved
# postreplay (optional, .q settings) -> {[hdbdir;date]} called after the save, clear and attribute reapply, before the hdb reload; an error stops end of day, as TorQ
```

Set `reloadenabled = true` **only** when a wdb is present in the stack — otherwise the EOD
writedown is deferred to a wdb that never calls back, and the data is never persisted.

The **schema comes from the tickerplant** (via `subdetails`), not a local `database.q` —
di.subscriptions defines the tables at root from what the TP returns.

## Behaviour

- **Startup**: `di.torq.servers` connects to the TP + HDB(s); block until a TP is up
  (`waitfortype`); `di.subscriptions.subscribe` registers for live data and replays the
  day's log up to the pre-subscription count.
- **Tickerplant loss**: with `replaylog` on (the default), the rdb exits with code 1 when its subscription
  connection to the tickerplant closes, so it must run under a restarter (the unit `torqx.sh export-systemd`
  writes restarts it). On restart it replays the whole log, where resubscribing would miss whatever the
  tickerplant received in between. With `replaylog` off it stays up, since a restart would start empty.
  TorQ's rdb stays up instead, as do versions before 0.9.0.
- **Accumulate** (`upd`, published at root): `insert`, as TorQ's default `upd`. It appends a
  table payload (live), a list-of-columns payload (replay) or a single row to the root table in
  place. Set at root **before** subscribing so replay drives it too.
- **End of day**: `.u.end[date]` (from a tickerplant or chainedtp) or root `endofday[date;data]` (from a
  segmented tickerplant, which also calls the logging `endofperiod` stub). Behaviour depends on `reloadenabled`:
  - **standalone** (`0b`, default): saves every non-ignored root table to `hdbdir` for `date`
    (`di.dbwrite.savedown` — manipulate, enumerate, splay, sort, attr, gc), clears each (`@[`.;t;0#]`),
    reapplies the in-memory attributes the clear drops (`` `g# `` on sym), calls `postreplay[hdbdir;date]`,
    then tells every connected HDB to `.hdb.reload[]`.
  - **wdb-fronted** (`1b`): a wdb owns the writedown, so di.torq.proc.rdb only **snapshots** the
    per-table row counts (`.z.m.eodtabcount`) and escapes — the data stays live and
    queryable. No save, no clear, no HDB notify. It waits for the wdb's `reload[date]`.
- **Reload** (`reload[date]`, published at root): the IPC entry point the **wdb** calls once
  it has persisted the prior day. Drops exactly the snapshotted row count from each table
  (`n _`, keeping the new day's ticks that arrived since EOD), reapplies attributes (the drop
  loses `` `g# `` etc.), garbage-collects, and clears the snapshot. Harmless if never called
  (standalone rdbs simply never receive it).
- **Gateway attributes** (`.proc.getattributes[]`, published at root, not exported):
  `` `partition`tables`schema!(dates held;tables`.;table!columns) ``. The gateway checks getdata's table and column
  names against `schema`. The dates start as the tickerplant's date (today until
  subscribed). End of day adds `date+1`, and drops `date` once the day leaves the rdb: after the standalone clear,
  or at the wdb's `reload[date]`, so a wdb-fronted rdb advertises both days in between.

## RDB / WDB interaction (why `reload` exists)

When both an rdb and a wdb subscribe to the same tickerplant, the wdb owns the on-disk
writedown and the rdb keeps the prior day **in memory, queryable**, until the wdb confirms
the data is safely on disk. The handshake at roll:

1. the tp broadcasts `(`endofday;date)` to both. The rdb (`reloadenabled=1b`) snapshots its
   row counts and returns — nothing saved, nothing cleared. New-day ticks keep landing.
2. the wdb flushes its buffer to disk, sorts, moves the partition into the hdb, then calls
   `(`reload;date)` on each rdb (and `.hdb.reload` on each hdb).
3. the rdb's `reload` drops the first `eodtabcount[t]` rows of each table — exactly the prior
   day the wdb just persisted — leaving the new day intact.

This mirrors `TorQ/code/processes/rdb.q`'s `reloadenabled`/`dropfirstnrows`. Responsibility
for the writedown is **explicit config** (`reloadenabled`), not auto-detection: the rdb never
probes for a wdb's existence (fail-fast / explicit-config, per the TorQ conventions).

## The EOD trigger (TP-driven, dated)

The RDB's writedown is triggered **by the tickerplant**, not a local timer — so it saves
exactly the day's data, only after the TP has sent its last message for the day. This
uses di.pubsub's `callendofday`, which broadcasts `(`.u.end;date)`.

## Not included (future / other-process / deprecated)

- **Gateway attribute push**: TorQ's `reloadenabled` EOD branch pushes its attributes to the gateways. Here the
  gateway pulls them at the wdb's `reloadend` instead. `parvaluesrc`/`pardefault` are not ported: the partition
  comes from the tickerplant's date, else today.
- **Subscription filters** (`subfiltered`) — experimental/incomplete upstream.
- **FinSpace/AWS** — stripped entirely.

## Module-namespace notes

di.torq.proc.rdb reads root tables with bare `value t` (bare **reads** fall through to root) and
clears them explicitly via `@[`.;…]`. `upd` is `t insert x` with the table name as a symbol, which
appends to the root table live, under `-11!` replay, and when the table does not exist yet; the
tests check the module's own namespace stays empty. An earlier `@[`.;t;{…}]` form copied the
whole table on every message (9ms and 25MB per one-row append at 1M rows).

## Testing

`test.csv` (k4unit) covers the dependency contract (init errors without `log`/`timer`), the
export surface, and standalone end of day (`test.q`: `init` runs to the tickerplant wait against
mocked servers): attributes kept, the save down hooks, the `reloadenabled` escape, and `upd`
(each payload shape, `-11!` replay, and an in-place append checked by bytes allocated). Against a
spawned tickerplant, `init` registers the tickerplant-loss observer on the subscription handle (none with
`replaylog` off), and a child process running it exits with code 1. The full subscribe → replay → live-capture → EOD-save → HDB-reload
flow is proven in the **TorqX-POC end-to-end** (`torqx.sh start tickerplant1 hdb feed1
rdb1`): the RDB replays the tp log on startup, accumulates live trade/quote, and on a
forced tickerplant `endofday` writes the partition to the HDB (verified on disk), clears,
and the HDB reloads to see it.

```q
q)k4unit:use`di.k4unit
q)k4unit.moduletest`di.torq.proc.rdb
```
