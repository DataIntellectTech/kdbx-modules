# di.torq.proc.gateway

A query gateway: the single point a client queries, which routes the query across backend
processes (rdb, hdb, …), joins the per-backend results, and replies. Thin **orchestration glue**
over three modules:

| Module | Role | Origin |
|---|---|---|
| `di.torq.servers` | discover + connect to the backend processes | TorqX |
| `di.serverselect` | registry of backends + servertype/attribute routing | vendored (kdbx-modules) |
| `di.asyncdispatch` | async scatter-gather: queue → dispatch → collect → join → reply | vendored (kdbx-modules) |

Ported from the `.gw` orchestration in `TorQ/code/processes/gateway.q`; the engine and routing
are the two vendored modules, so di.torq.proc.gateway itself is small.

## Dependencies

- **Injected** (from di.torq): `log`, `timer`, `handlers`.
- **Hard** (`use`-imported): `di.torq.servers`, `di.serverselect`, `di.asyncdispatch`.

Both vendored modules take the **binary `{[c;m]}`** log dep — the same contract di.torq injects —
so di.torq.proc.gateway passes the injected `log` straight through (no adapter, unlike di.dbwrite).

## Config

```toml
backendtypes = "rdb hdb"   # proctype(s) to connect to and route queries across (default `rdb`hdb)
synccallsallowed = false   # allow syncexec/syncexecj and a sync getdata (passed to di.asyncdispatch and di.dataaccess)
errorprefix = "error: "    # prefix on error strings returned to clients
kxdash = false             # wire kxdash.q so KX Dashboards can query the gateway (TorQ's .kxdash.enabled)
rolltimezone = "GMT"       # the tickerplants' roll (default GMT, GMT, 0D), for getdata's partitions
datatimezone = "GMT"
rolltimeoffset = "0D00:00:00"
```

di.torq declares the roll settings in `settings/default.q` (GMT, GMT, midnight, as TorQ); override them in the app's
default tier (TorqX `appconfig/settings/default.toml`), so the tickerplants and the gateway share them. The gateway
initialises di.eodtime with them and passes it to di.dataaccess, so getdata routing, the EOD hold and the out-of-range
check use the tickerplant's partitions: with a 17:00 America/New_York roll, partition D starts at 17:00 New York time on
D, 22:00 GMT in winter and 21:00 in summer. Times, a getdata's `starttime` and `endtime` included, are on the data clock
(see di.eodtime).

## Client API (published at root `.gw.*`)

- `.gw.asyncexec[query;servertypes]` — run `query` on one backend of each servertype, `raze` the
  results, reply to the client. Deferred-sync: the client does
  `neg[h](`.gw.asyncexec;query;`rdb`hdb); h[]`.
- `.gw.asyncexecjpt[query;servertypes;join;postback;timeout]` — full control: custom join function,
  postback wrapper (`()` for none), and per-query timeout.
- `.gw.syncexec[query;servertypes]` — run `query` on one backend of each servertype, `raze` the
  results, reply to the client. Synchronous: the client does
  `h(`.gw.syncexec;query;`rdb`hdb)`. Needs `synccallsallowed = true`.
- `.gw.syncexecj[query;servertypes;join]` — as `syncexec`, with a custom join function.
- `.gw.getdata[dict]` — di.dataaccess's `getdata`: one dict (`tablename`, `starttime`, `endtime`, plus optional
  `grouping`, `aggregations`, `columns`, `filters`, `ordering`, `sublist`, `instruments`, `instrumentcolumn`, `timebar`,
  `freeformwhere`, `freeformby`, `freeformcolumn`; see di.dataaccess). Held through an EOD
  reload (below); a malformed dict is answered with its input error at once.
  Called async (or deferred-sync) it replies like `asyncexec`; called sync, `h(`.gw.getdata;dict)`, it replies like
  `syncexec` and needs `synccallsallowed = true`. It replaces the earlier five-argument form.
  Its backends are picked from the advertised `partition` attributes (see Attribute routing).

`servertypes` is a **symbol list** (e.g. `` `rdb`hdb ``) or an **attribute dict** (see Attribute routing).
`query` is any value passed to `value` on the backend (a q string, or a `(func;args…)` parse tree).

## EOD reload gate (published at root `.gw.reload`)

The wdb calls `(`.gw.reload;`reloadstart)` after moving its partition into the hdb and running `postreplay`, just
before the hdb/rdb reload, and `(`.gw.reload;`reloadend)` after they have reloaded (di.torq.proc.wdb's `informgateway` already sends
these — building this module makes that loop live). Between the two, as TorQ, a new query that could straddle the
rdb-drop / hdb-reload window is **held** and answered after the reload; the client just waits:

- `asyncexec`, `asyncexecjpt`, `syncexec`, `syncexecj` spanning more than one server type wait in di.asyncdispatch's
  queue (its `setholdfn` hook, as TorQ's `canberun`). Their timeouts keep counting, and a client that disconnects is
  cleaned up as usual.
- `getdata` is held by the gateway before routing when its range covers more than one partition, or reads the rdb
  before the current partition (just after the roll the rdb still holds the partition being moved). It is replayed
  through di.dataaccess's `getdatato` on the new partitions. A malformed dict is never held; it gets its input error
  at once.
- Single-type queries run during the reload, as TorQ.

`reloadstart` also errors multi-type queries and getdata requests already in flight ("query did not return prior
to eod reload"), as TorQ. `reloadend` refreshes the backend registry and partitions, then releases the held
queries. Exec queries can't be dated, so a single-type `asyncexec` that reads yesterday from the rdb is the
caller's concern. If the wdb dies mid-EOD, queries stay held until `.gw.reload[`reloadend]` is sent by hand.

## Attribute routing

A dict in place of the server types sends the query to the backends that hold the data, matched by di.serverselect
(keys `servertype`, `attributetype` and `besteffort` as there):

```q
neg[h](`.gw.asyncexec;"select from trade where date=2026.12.05";`partition`tables!(enlist 2026.12.05;enlist`trade))
```

Backends advertise a dict through `.proc.getattributes[]`: di.torq.proc.rdb and di.torq.proc.hdb publish
`` `partition`tables`schema ``, and app code may replace it with other keys. di.torq.servers reads it on connect, and
`reloadend` reads it again from every backend; a backend whose call fails keeps the attributes it had. A backend
without `.proc.getattributes` (the idb) reports `()!()`, on connect and at `reloadend` alike, so it isn't warned
about, and only matches a dict with no attribute keys.

`getdata` routes by the same attributes: each type covers its advertised dates, a date held by two types is read from
the earlier one, and the earliest and latest types cover all time before and after. A getdata that ends before every
advertised date, or falls between types, errors; one after them goes to the latest type. With no `partition` advertised,
or with any that are not dates, it falls back to the rdb from the current partition and the hdb before; a per-table
`partition` dict is razed. Once any type advertises `partition`, a type that advertises none is left out of getdata, and
the gateway logs a warning naming it. Each date covers its partition as the tickerplant rolls it; a date `starttime` or
`endtime` is a calendar day, as TorQ. So the rdb, hdb and gateway are upgraded together: getdata needs di.torq.proc.rdb
0.7.0 and di.torq.proc.hdb 0.3.0 or later once either advertises.

`getdata` checks names against the advertised `tables` and `schema`: the gateway joins each table's columns across
backends and passes them to di.dataaccess (`setschemas`) with the partitions. With no `tables` nothing is checked, and
without a `schema` (rdb before 0.8.0, hdb before 0.4.0) only the table; the gateway warns of both.

Differences from TorQ:

- a dict query goes to the matched server types, one server each, where TorQ sends it to the matched servers;
- getdata uses the active servers of each type, with their dates joined, where TorQ uses the first server of each type;
  as TorQ, a type with none up keeps its last server's attributes, so a request over its range gets TorQ's inactive
  error at once;
- getdata refuses a table no backend advertises but routes by time only, where TorQ also leaves out the servers
  whose tables lack it; and it has no int-partition handling;
- a getdata after every advertised date goes to the latest type, where TorQ errors;
- the rdb's attributes are read at `reloadend`, not pushed by the rdb at end of day;
- the idb advertises no partition, where TorQ's advertises its current partition and loses today to the rdb by
  connection order;
- a dict that matches no server gets di.serverselect's error message, not TorQ's;
- the rdb's partition starts at the tickerplant's date (`.u.d`), else `.z.d` (UTC), where TorQ uses `parvaluesrc` and
  `pardefault` (`.z.D`);
- getdata's split between types, the EOD hold and the out-of-range check follow the tickerplant's roll, where TorQ's
  gateway splits by calendar day and only its backend follows the roll;
- one roll for every table, where TorQ reads it per table from `tableproperties.csv`, and date partitions only.

Limits:

- one server per type: servers of the same type holding different (sharded) data are not routed correctly. Routing
  to the matched servers is future work;
- the idb advertises no `partition`, as its part of today overlaps the rdb's (see di.torq.proc.idb);
- after a forced end of day, getdata misses the rdb's rows until the scheduled roll: the rdb advertises the next date,
  whose coverage starts at the scheduled roll time (`getpartitionstart`), so times before it go to the hdb, which
  doesn't hold the rows the rdb has taken since the forced roll. Routing the rdb from when its day actually started
  is future work;
- from the roll to `reloadend` an attribute-dict query for the new day errors (getdata is unaffected);
- without a wdb sending `.gw.reload`, attributes are only read on connect;
- the refresh is a sync call to each backend;
- on a day the clocks change, a row near the roll can be read from the neighbouring partition (see di.eodtime; TorQ
  has the same edge);
- don't set the roll at a time the clocks skip or repeat in rolltimezone (see di.eodtime);
- times a feed stamps itself are taken to be in `datatimezone`, and one roll and data timezone apply to every table.

## KX Dashboards (`kxdash.q`)

TorQ's `code/gateway/kxdash.q` (`.kxdash`): KX Dashboards queries the gateway. `kxdash.q` loads with the gateway but
wires nothing until `kxdash = true`; off, nothing is registered on `.z.ps` and nothing is published.

A dashboard data source calls `` .kxdash.dashexec["select from trade";`rdb`hdb;raze] ``:

1. Dashboards sends `(fn;f;w;r;(limit;query);user)`.
2. A `.z.ps` `pre` hook (`kxdash`) keeps the ids `o` (`last value f`), `w`, `r` and the row limit, and passes `query`
   on, so the exec owner (di.permissions, when on) checks and runs it. Only a query that calls `.kxdash.dashexec` is
   caught; anything else in the dashboard format, such as the connection test, runs as sent.
3. `.kxdash.dashexec[q;s;j]` dispatches through `asyncexecjpt` with the postback `` (`.kxdash.tag;ids) ``. A direct
   call, not from a dashboard query, signals `kxdash: dashexec only runs from a dashboard query`.
4. A reply formatter, installed with di.asyncdispatch's `setformatresponse`, turns the tagged reply into
   `` (`.dash.rcv_msg;w;o;r;data) ``, with `data` cut to the row limit, or `` (`.dash.snd_err;w;r;error) `` for any
   error after dispatch: backend error, failed join, timeout, EOD reload or backend disconnect.

A dashboard parameter must reach the backend as data, in a `(function;argument)` pair, since the query string runs
on the backend: `` {[X] .kxdash.dashexec[({[s] select from trade where sym=s};X);`rdb;raze]} ``.

Also published at root: `.api.getFunctions[]`, which Dashboards expects. It returns `()`; an existing one is kept.
If `.z.ps` has no exec owner, an owner `kxdashdefault` running `value` is registered, as KDB-X does.

**Permissions.** No grants are made by default. With di.permissions on, a dashboard user needs `.kxdash.dashexec`
(checked on the query string), `.api.getFunctions`, read on `.dash.u` (Dashboards' own function names that root
variable, and di.permissions checks every root variable a lambda names), and whatever the backend query uses.

**Differs from TorQ:**

- Turned on by the gateway's `kxdash` setting, not `.kxdash.enabled`; `dashps` and `dashparams` aren't published.
- A di.torq.handlers `pre` hook, where TorQ replaced `.z.ps` and ran each message twice. A message runs once, is
  permission-checked, and keeps the client tracking, query logging and zpsignore wrappers.
- Replies are built by the formatter, with no `dashremote` and no `.gw.formatresponse` override, so backends run the
  user's query unchanged.
- Errors after dispatch are `.dash.snd_err`; TorQ sent plain strings for timeouts, EOD and disconnects.

**Limits:**

- Errors before dispatch, such as the `permissioned` refusal, are plain strings, as in TorQ.
- A server type with no backend gets no reply, as for `.gw.asyncexec`.
- Dashboard queries have no timeout (`0Wn`), as in TorQ.
- kxdash owns the dispatcher's `formatresponse`, so a later `setformatresponse` replaces it.
- With `kxdashdefault`, di.torq.handlers rejects a later exec owner under another name, and every async message,
  backend results included, goes through the handlers dispatcher. An async string assignment still lands at root
  (the tests check this).

## How it wires together (init)

1. init di.serverselect + di.asyncdispatch with the injected `log`.
2. point asyncdispatch's **server source** at serverselect (`setavailableservers`), so serverselect
   is the single registry and asyncdispatch dispatches against it.
3. publish asyncdispatch's result/error callbacks at `.gw.addserverresult`/`.gw.addservererror` and
   `setcallbacks` to them (the vendored asyncdispatch bakes these into the shipped executor, so
   backends need no cooperating code — see the patch note in di.asyncdispatch).
4. connect to `backendtypes` via di.torq.servers and register them into serverselect.
5. register `.z.po`/`.z.pc` callbacks via the handlers dep (client tracking; backend/client
   disconnect cleanup + serverselect deactivate). `.z.ps` `exec` defaults to `value`, so client
   async calls and backend async replies dispatch without extra wiring.
6. with `kxdash` set, run `wirekxdash` (`kxdash.q`). Under di.torq it is deferred through `.proc.addinitlist`, so
   it runs after `initpermissions` and before the `.z.ps` wrappers; it installs the reply formatter, registers a
   `.z.ps` `pre` hook, and a default `value` exec owner if `.z.ps` has none.
7. publish `.gw.*` entry points; schedule asyncdispatch housekeeping (`checktimeout`,
   `removequeries`, `removeinactive`, `removeclients`) on the injected timer.

## Not included (v1) / notes

- **No per-backend query serialisation.** With the server source pointed at di.serverselect (which
  has no `inuse` state), asyncdispatch doesn't hold one-query-per-backend. Fine for POC volumes;
  backends serialise internally.
- **A second server of the same type is failover only, not load spreading.** di.asyncdispatch sends a
  query to the first active backend of each requested type (`first handle by servertype`), and with no
  in-use state that is the same backend even while it is busy. With hdb1 and hdb2, every hdb query goes
  to hdb1 while it is up; hdb2 answers only when hdb1 is unavailable. TorQ's gateway also picks the first
  server of the type, though only among those not already running a query (`gateway.q:494-497`).
- **Removed:** finspace.

## Testing

`test.csv` (k4unit) covers the dependency contract (init errors without log/timer/handlers) and the
export surface, and drives a real gateway with two backends for the EOD reload gate and the
`syncexec`/`syncexecj` replies. The fixture gateway has `kxdash` on, so it also runs KX Dashboards queries,
and every other row checks that ordinary clients are unaffected; unit rows cover kxdash's hook, `dashexec`'s refusals
and the reply formatter.
The full client → gateway → scatter-gather → rdb+hdb → join → reply flow (and the
EOD reload gate with the wdb) is proven in the **TorqX-POC end-to-end**
(`torqx.sh start tickerplant1 hdb feed1 rdb1 wdb1 gateway1`).

```q
q)k4unit:use`di.k4unit
q)k4unit.moduletest`di.torq.proc.gateway
```

## Setup Guide: KX Dashboards with TorqX-POC

gateway1 runs the kxdash.q in the kdbx-modules checkout that the POC's `setenv.sh` points at (`TORQXHOME`).

1. **Turn it on.** Add `kxdash = true` to `appconfig/settings/gateway1.toml`.
2. **Grant a dashboard user.** The POC has permissions on and gateway1 is `permissioned`. Put the grants in
   `appconfig/permissions/gateway.q`, which loads on the gateway only:

   ```q
   pm:use`di.permissions;
   pm[`grantfunction][`.kxdash.dashexec;`reader;{1b}];
   pm[`grantfunction][`.api.getFunctions;`reader;{1b}];
   / KX Dashboards' own function reads its root variable .dash.u
   pm[`grantaccess][`.dash.u;`readers;`read];
   ```

   `trader` (password `traderpass`, role `reader`) can then use Dashboards; `torqx` is a superuser and needs none.
3. **Restart gateway1** (`source ./setenv.sh; torqx.sh stop gateway1; torqx.sh start gateway1`). Its log,
   `/tmp/torqx_<stackid>_gateway1.log`, shows `KX Dashboards queries are on`, and from q
   `` (hopen`::5306:trader:traderpass)".api.getFunctions[]" `` returns `()`.
4. **Connect Dashboards.** Add a kdb+/q connection to `localhost:5306` with that user, and use a data source such as
   `` .kxdash.dashexec["select from trade";`rdb`hdb;raze] ``.
