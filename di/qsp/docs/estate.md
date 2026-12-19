# qsp across an estate: the compiler plans, the data's own processes execute

How to run qsp over an existing estate of gateways, RDBs and HDBs, for many users and agents, with
no qsp in the data path.

## The idea

qsp doesn't need the data to decide what a user may run. Given the policy, the user, the query and
the partition list, it produces either a refusal or a rewritten q expression with the user's row
filters, columns and guards in it. That expression is ordinary q: any process that holds the data
can evaluate it, and none of them needs qsp installed.

```
 client ──(`.qsp.execasr;q;user;ctx)──▶ COMPILER: qsp, the policy, the catalogue, no data
 (agenticq,  ◀── the result and a receipt,     │ compile: a plan sealed for its executor, or a refusal
  a q user)      or a refusal as data          ├──(`planasync;id;plan)──▶ EXECUTORS: your gateway + estate/exec.q
                                               │◀── attested result (value, hash, sig)
                                               └ finalize: receipt, audit ──▶ AUDIT LOG
```

| part | holds | does |
|---|---|---|
| **compiler** (`qsp.planner`, `qsp.executors`) | the policy and its `defs.q`, the catalogue, the plan and receipt keys | parses, rewrites, runs the filters' lookups, checks, seals plans, sends them to the executors, finalizes and signs receipts |
| **executors** | the data, the plan key of their class | evaluate sealed plans and nothing else from the compiler's login |
| **audit log** | every decision and receipt | append-only, durable, queryable by compliance |

A client sends the compiler what it would send any qsp server, as a gateway login, and gets the
same answer back: it never sees plans, keys or executors. The compiler waits on nothing - a sync
request is answered by deferred response, an async one by its reply - so it serves others while the
executors work, and a plan over several processes runs its steps side by side.

## Run it

```q
qsp:use`di.qsp;
p:qsp.fromfiles "policy";
qsp.planner["catalogue.csv";"/keys"];            / /keys/<via>/<kid>.key per executor class
qsp.executors ([gw:([host:"gw1";port:5013;login:`qsp;pass:getenv`EXEC_PASS])]);
qsp.held[`rdb1;enlist .z.D];                      / what each source holds: see examples/ticker
qsp.serve p;
```

Each executor loads `estate/exec.q` after its own code, with the plan keys of its class and the
compiler's login as its only agent: `q gw.q -p 5013 -plankeys /keys/gw -agents qsp`, then
`\l exec.q`. [examples/ticker](../examples/ticker/README.md) runs the whole path on a kdb+tick
stack; `estate/test/` is a small estate the tests start (`q di/qsp/bin/test.q -suite
di.qsp.estate`).

## Why this shape

- **No query waits in qsp.** Compiling takes milliseconds; the work happens where the data is, on
  as many executors as you run.
- **Result bounds are enforced at the executor.** They travel inside the plan, so an oversized
  result is refused there and never sent.
- **The compiler is stateless but for its keys.** Its state is the policy (a versioned artifact)
  and the audit log (external). Restarting one loses nothing.
- **Executors stay as they are, plus one handler.** They accept only plans the compiler sealed from
  its login, so that login is no master key. The keys that matter are the compiler's.
- **Every client gets the same answers.** They all send execasr, so they refuse, rewrite and
  receipt identically.

## The contracts

### compile: `(user; query; context) → plan | refusal`

The compiler runs every check that needs no data: the user is a user of the policy, the query
parses, the walker rewrites it (tables, columns, row filters, functions), the full-scan check, the
`maxpartitions` check against the catalogue, and the rate limit.

A **plan** (`qsp.plan`) is a dictionary, in this order:

| field | |
|---|---|
| `id` | the plan's id: it runs once |
| `user` | who it runs as |
| `policy` | the policy's hash |
| `issued`, `expires` | when it was sealed, and when it stops being valid (`planttl`, 30 seconds) |
| `ctx` | who asked and why: session, turn, question, model, original, fixes |
| `via` | the executor class that runs it, from the catalogue |
| `query`, `rewritten` | what was asked, and what runs, as q-SQL text |
| `parts` | `((source;expr);...)`: where each piece runs and what it evaluates, in the gateway's own route format |
| `kid` | the plan key that sealed it: the class's newest |
| `sig` | HMAC-SHA1, under that key, of `-8!` of every field before it |

**The result bounds travel in each `expr`.** It is the rewritten tree wrapped in a self-contained
lambda holding `maxrows`, `maxsize` and, where the policy has one, the `mingroup` count query and
threshold. qsp's guards already travel in trees as lambdas, so this is the same technique, applied
after evaluation instead of during it.

A **refusal** is what `execasr` returns today: `reason`, `code`, `kind`, `subject`. It's recorded
in the audit log at compile time.

### execute: `plan → (value; hash; sig) | error`

An executor is your gateway with a small handler loaded, `estate/exec.q`: no qsp, about 120 lines
with its comments, holding the plan keys of its class. For `` (`plan;p) ``, or `` (`planasync;cid;p) ``
answered with `` (`.exec.done;cid;ok;value) ``, it:

1. checks the plan: its `kid` is a key it holds, `sig` verifies, it hasn't expired, its `id` hasn't
   run, and every part names a process the gateway routes to;
2. sends each part through the gateway's own routing, so `expr` is evaluated on that process under
   its own `-T` and `-w`;
3. attests the result: `` `value`hash`sig ``, where `hash` is the hex SHA-1 of `-8!value` and `sig`
   is HMAC-SHA1 of `-8!(plan id;hash)` under the plan's key.

From the logins in `-agents` (the compiler's), it refuses anything that isn't a plan. A refusal from
the bounds (too many rows, a group too small) comes back as data, like any refusal.

`exec.q` is written for the ticker example's gateway: it uses that gateway's `route` function,
`ports` dictionary and request table. Another gateway (TorQ's `.gw.syncexec`, your own) needs a
handler of its own that does the same three things, and routing each part stays the gateway's job.

### finalize: `(plan; attested result) → receipt`

`finalizeplan` checks the plan is one this compiler sealed and unchanged, and checks the
attestation, so a receipt is for what the executor returned. It issues the receipt (user, query,
rewrite, filters, partitions, result hash, policy hash) and records the decision. `failplan`
records a plan the executor refused: a bound, the timeout, an expired plan. Values of a result
with at most `receiptcells` cells are kept with the receipt.

### The audit log

Every decision (planned, allowed, denied, error) and every receipt. qsp keeps the latest
`auditmax` decisions and `receiptmax` receipts in memory, where `receipt[id]`, `history[user]` and
`verify` read them, and `qsp.auditsink` hands each one on as it is made: the ticker example's
compiler writes them to a file as JSON lines (`-audit FILE`). In production, send them somewhere append-only and durable that
compliance owns, such as a tickerplant table or a journal that rolls into an HDB of its own.

## Identity

- **At the edge:** whatever authenticates people - agenticq's edge takes OIDC tokens, an SSO
  proxy's header or a users file - maps them to the policy's user names.
- **Inward:** the client passes the user to the compiler as a gateway login listed in
  `gateways.csv`. The user ends up as literals in the plan. Executors never authenticate people,
  only plans.

## The cache

`di.qsp.cache` wraps an evaluator, so it sits where queries are evaluated: in front of a gateway
(`bin/serve.q -gw -cache`, [gateway.md](gateway.md)), or in an executor's handler, with a shared
store so every instance sees every result. Freshness is unchanged: di.state fingerprints of the
row-filter functions and the tables they read, taken where the data is, plus `.Q.pv` for ranged
reads.

## Decisions

| question | decision | why |
|---|---|---|
| plan keys | one per executor class (`rdb`, `hdb`, `rts` ...) | a leaked key runs plans on one class only |
| the compiler | a separate service | the signing keys stay in one process; no client can sign |
| ranges across real-time and historical data | the compiler splits them, from the catalogue | it knows where each table lives; the agent doesn't need to |
| who runs a plan | the compiler, sending it to the executor | a client sends one message, whatever the estate |
| where tables live | the compiler's catalogue; the agent sees logical tables | below |
| the policy | one per estate, over logical tables; never per process | below |

## Where tables live: the catalogue

The compiler, not the agent, knows the estate. Beside the policy is a **catalogue**, a file that
grants nothing and says where each logical table's rows are:

```
table,source,rows,via
trade,rdb1,today,gw
quote,rdb1,today,gw
orders,rdb2,today,gw
execs,rdb2,today,gw
trade,hdb,history,gw
orders,hdb,history,gw
execs,hdb,history,gw
instruments,reference,all,gw
```

`source` is the process's name as the gateway routes to it. `rows` is `today` (an RDB: the policy
clock's date, held without the `date` column), `history` (an HDB: every earlier date) or `all` (not
partitioned). `via` is the executor class whose plan key seals plans for it. Views on a real-time
subscriber, such as the ticker's `blotter[]`, aren't in the catalogue yet: the policy grants tables,
not functions over them.

With it, the compiler turns one logical query into plans for each source:
- **A date range** across sources becomes one plan per source, unioned. That's what `getData`
  does by hand today, done here for any query. An aggregation over today and earlier days that
  isn't grouped by date is refused (`plan.split`), with what to ask instead.
- **A join across processes** (`execs aj quote` for today: rdb2 and rdb1) becomes a plan per read,
  each filtered and projected at its source, joined at the compiler. The cache's code already
  splits a tree into its reads and the q that joins them (`cache/init.q`, `sub`). The bounds apply
  to each part, so a part too big to ship is refused with advice to aggregate or narrow, as
  `estimate` gives today.
- **A uniform schema.** An RDB's tables have no `date` column, and the ticker stack's `time` is a
  timespan. The catalogue says how a source presents the logical schema (here: `date` is today),
  so the agent writes the same q for today and last month.
- **End of day.** Which source holds a date changes at midnight, and the ticker writer's own
  comment notes a window where yesterday is in both. The catalogue's `rows` rule is evaluated per
  query, from each source's partition list, refreshed on a timer, so a date is read from exactly
  one place.

**What the agent sees** through `brief` is logical: tables, columns, descriptions, and for each
table its **freshness** ("today: live, seconds old; history: to yesterday, written at end of
day"), so it can say "as of". It never sees process names. Where location makes a query
expensive, a cross-process join of raw rows, it learns that from `estimate` or a refusal, which is
how it learns every other cost.

Exposing topology to the agent would be the wrong fix. It would make every answer depend on the
estate's layout, and the layout changes: replicas, a new RDB, a table moved.

## One policy, over logical tables

A grant is about what the data is, not where it sits. The same rows move from the RDB to the HDB
every night. If access were per process, a user's view of yesterday would change at midnight, and
nobody would have decided that.

So there's one policy for the estate, with grants on logical tables. The distinctions that look
like "RDB versus HDB" are almost always about time, and the policy expresses time already:

| need | how |
|---|---|
| traders see today's orders, not history | a row filter: `` date>=`date$qsp.NOW `` |
| delayed market data for unlicensed users | `qsp.aged[time;0D00:15]`, as now |
| research never sees the live day | `qsp.aged[date;1D]` |

The one need it can't express is **a column visible only for some rows**: say, `clientId` for
today's orders but masked in history, for data retention. Grants union, so two groups (all
columns today, fewer columns always) would add up to `clientId` everywhere. That needs a new kind
of grant, a masked column (`clientId` where `` date>=`date$qsp.NOW ``, null elsewhere), applied in the
rewrite. It belongs to the policy, not the topology, because the same need arises within one HDB.

**Different data under one name** (an equities HDB and an FX HDB both with `trade`) means two
logical tables, named apart in the catalogue (`trade`, `fxtrade`), each with its own grants. If
different teams own them, they can keep separate policies, served by the same compiler.

## The testbed: the ticker estate

A vanilla kdb+tick estate, from the ticker repository (`examples/ticker/run.sh` starts it):

| process | port | holds |
|---|---|---|
| tp | 5010 | the tickerplant: `quote`, `trade`, `orders`, `routes`, `execs` |
| rdb1 | 5011 | today's `quote`, `trade` |
| rdb2 | 5016 | today's `orders`, `routes`, `execs` |
| hdb | 5012 | history, all five, written by the end-of-day writer (5017) |
| gw | 5013 | the ticker's gateway: deferred-sync, routes `getData` by date; `` (`query;proc;q) `` passes through |
| tca | 5014 | real-time analytics: `blotter[]`, `isReport[]`, `spreadAnalysis[]`, `markouts[]` |
| feed | 5015 | market data and an execution engine, with knobs for the scenarios |

It has every hard case: tables split across RDBs, a date range across RDB and HDB, a join across
two processes, computed views on a real-time subscriber, and an end-of-day boundary.

**Where the plan check goes:** in the gateway, the one place every query already passes. For the
compiler's login, its passthrough becomes "signed plans only". Nothing changes in the RDBs, the HDB
or the tickerplant. In production the RDBs and HDB must also accept only the gateway, and the
gateway must authenticate its clients. The testbed does neither: its processes have no logins, so
anyone who can reach them can read them directly.

It now has a week of history (`backfill.q`), a policy over its five tables with descriptions for
every column, a catalogue, a compiler and the gateway's `exec.q`: see
[examples/ticker/README.md](../examples/ticker/README.md) to run the whole path. The analytics
views are not in the policy yet.
