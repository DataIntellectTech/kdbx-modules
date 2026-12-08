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
```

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
  `grouping`, `aggregations`, `columns`, `filters`, `ordering`, `sublist`; see di.dataaccess). Held through an EOD
  reload (below); a malformed dict is answered with its input error at once.
  Called async (or deferred-sync) it replies like `asyncexec`; called sync, `h(`.gw.getdata;dict)`, it replies like
  `syncexec` and needs `synccallsallowed = true`. It replaces the earlier five-argument form.

`servertypes` is a **symbol list** (e.g. `` `rdb`hdb ``) or an **attribute dict** (routed via
di.serverselect — see the scope note). `query` is any value passed to `value` on the backend
(a q string, or a `(func;args…)` parse tree).

## EOD reload gate (published at root `.gw.reload`)

The wdb calls `(`.gw.reload;`reloadstart)` before moving its partition into the hdb and
`(`.gw.reload;`reloadend)` after the hdb/rdb have reloaded (di.torq.proc.wdb's `informgateway` already sends
these — building this module makes that loop live). Between the two, as TorQ, a new query that could straddle the
rdb-drop / hdb-reload window is **held** and answered after the reload; the client just waits:

- `asyncexec`, `asyncexecjpt`, `syncexec`, `syncexecj` spanning more than one server type wait in di.asyncdispatch's
  queue (its `setholdfn` hook, as TorQ's `canberun`). Their timeouts keep counting, and a client that disconnects is
  cleaned up as usual.
- `getdata` is held by the gateway before routing when its range covers more than one partition, or reads the rdb
  before today (just after midnight the rdb still holds the day being moved). It is replayed through
  di.dataaccess's `getdatato` on the new partitions. A malformed dict is never held; it gets its input error at once.
- Single-type queries run during the reload, as TorQ.

`reloadstart` also errors multi-type queries and getdata requests already in flight ("query did not return prior
to eod reload"), as TorQ. `reloadend` refreshes the backend registry and partitions, then releases the held
queries. Exec queries can't be dated, so a single-type `asyncexec` that reads yesterday from the rdb is the
caller's concern. If the wdb dies mid-EOD, queries stay held until `.gw.reload[`reloadend]` is sent by hand.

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
6. publish `.gw.*` entry points; schedule asyncdispatch housekeeping (`checktimeout`,
   `removequeries`, `removeinactive`, `removeclients`) on the injected timer.

## Not included (v1) / notes

- **Attribute routing needs backend attribute reporting.** di.serverselect can route by an attribute
  dict (e.g. which servers hold a date range), but backends must report those attributes and
  di.torq.servers/di.torq.proc.rdb/di.torq.proc.hdb don't yet — so v1 registers backends with **empty attributes** and
  attribute-dict queries degrade/err until that plumbing lands. Servertype-list routing is the v1
  happy path.
- **No per-backend query serialisation.** With the server source pointed at di.serverselect (which
  has no `inuse` state), asyncdispatch doesn't hold one-query-per-backend. Fine for POC volumes;
  backends serialise internally.
- **Deferred:** permissions, kxdash. **Removed:** finspace.

## Testing

`test.csv` (k4unit) covers the dependency contract (init errors without log/timer/handlers) and the
export surface, and drives a real gateway with two backends for the EOD reload gate and the
`syncexec`/`syncexecj` replies. The full client → gateway → scatter-gather → rdb+hdb → join → reply flow (and the
EOD reload gate with the wdb) is proven in the **TorqX-POC end-to-end**
(`torqx.sh start tickerplant1 hdb feed1 rdb1 wdb1 gateway1`).

```q
q)k4unit:use`di.k4unit
q)k4unit.moduletest`di.torq.proc.gateway
```
