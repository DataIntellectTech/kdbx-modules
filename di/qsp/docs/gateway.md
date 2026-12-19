# qsp in front of your gateway

qsp does not need the data to check a query. It needs the policy and the partition list. So the
data can stay in the process that holds it now, your gateway or HDB, and qsp runs in a process of
its own that holds only the policy. Clients - agenticq, a q user - talk to that process as they
would to any qsp server.

```
client ──IPC──▶ qsp: the policy, no data ──(eval;tree)──▶ your gateway / HDB
                 rewrite, check, audit, receipt              evaluates; needs no qsp
```

qsp's server evaluates every policed query with the `.z.pg` (or `.z.ps`) that was set before
`qsp.serve`, sending it `(eval;rewritten tree)`. `bin/serve.q -gw` sets one that forwards to the
gateway, so the gateway evaluates what qsp has already rewritten. qsp's guards travel inside the
tree as lambdas, so the gateway needs no qsp.

## Run it

qsp's equities example as two processes, with the cache. From the repository root:

```sh
q di/qsp/examples/gateway/data.q -p 5200                      # the data: stands in for your gateway
q di/qsp/bin/serve.q -p 5100 -U users.txt -gw localhost:5200 \
  -policy di/qsp/examples/equities/policy -gateway agenticq -cache /tmp/qsp-cache -watch 10
```

`data.q` loads the database (build it once with `q di/qsp/examples/equities/hdb.q -q`) and the
policy's `defs.q`, whose functions the row filters call. `-large` loads the large equities HDB, and
`-db DIR -policy DIR` any other. It counts what it evaluates for qsp in `.gw.n` and `.gw.ms`: the
work the cache saves, measured where it happens.

| `bin/serve.q` flag | |
|---|---|
| `-gw HOST:PORT` | the data process; `-gwlogin L -gwpass P` to log in to it |
| `-policy DIR` | the policy; match the data process's `defs.q` |
| `-gateway L` | logins that may name users, such as agenticq's |
| `-cache DIR` | keep results by the md5 of the rewrite, in memory and in DIR (`""` for memory only). Without it, nothing is kept |
| `-watch SECS` | every SECS, evaluate again each kept result whose dependencies changed. Needs di.state on `QPATH` (its directory at `di/state`) |

Point agenticq at port 5100 as the `-gateway` login. In the qsp process's console, which is not
policed, `ca.stats[]` shows the cache's hits, misses and refreshes.

**See a result refreshed.** `cash_head`'s row filter is `desk in deskof qsp.USER`, and `deskof`
reads `deskheads`. Ask `select n:count orderID by desk from orders where date=2026.10.08` as
`cash_head`, then in the data process make them head the ETF desk too:

```q
deskheads,:([]user:enlist`cash_head;desk:enlist`ETF)
```

Within 10 seconds qsp evaluates the kept result again, and the same query returns both desks,
still from the cache.

### Look inside the cache

```q
ca.stats[]                       / hits, joined, misses, kept, refreshed, dropped; entries, bytes
ca.entries[]                     / one row per result in memory: id, bytes, keptat, hits, tree, deps
ca.disk[]                        / what is in the cache directory: id, bytes, inmem
ca.result k                      / a result's value: from memory, else from disk
ca.depsof k                      / what it depends on: name!di.state fingerprint, `missing for no value
ca.keyof qsp.rewrite[p;`cash_head;"select ..."]   / the id a query is kept under
ca.check[]                       / check dependencies now
ca.clear[]                       / drop everything, in memory and on disk
```

A result's id is the md5 of the tree qsp evaluated. On disk, `dir/<first 8 hex>/<the rest>` is one
file, `-8!(fingerprints;value)`.

### Measure it on real traffic

`bench.q` replays queries through a qsp process, in their order and as their users, and times each
one, reading the data process's counters before and after. The queries are a CSV of `user,text`,
or a copy of an agenticq journal. Run it once against `serve.q -gw` without `-cache`, once with:

```sh
q di/qsp/examples/gateway/bench.q -queries /tmp/bench/agenticq.log -passes 2 -out /tmp/bench/cache.csv -q
```

| flag | |
|---|---|
| `-queries FILE` | a CSV of `user,text`, or a copy of `agenticq.log` (copy it: opening a store rewrites it) |
| `-qsp`, `-login`, `-data` | the qsp and data processes (defaults `localhost:5100`, `gateway`, none) |
| `-users u1,u2` | whose queries to replay (default: every user the policy knows) |
| `-passes N` | replay N times. Pass 1 is the traffic as it happened; later passes show a warm cache |
| `-out FILE` | each query's pass, user, repeat flag, status, rows and ms, as CSV |

On 23 November 2026, one day's 53 agent queries against the large HDB: pass 1 took 16.6 s with the
cache against 22.9 s without (14 of 53 never reached the data process, though only 8 were exact
repeats); pass 2, every query seen before, 0.64 s against 20.5 s, its median query 3.6 ms.

### Tests

`q di/qsp/bin/test.q -suite di.qsp.cache -q`. The watch tests need di.state on `QPATH`, and are
skipped, saying so, without it.

## The cache

`bin/serve.q -gw` wraps its evaluator with `di.qsp.cache`:

```q
ca:use`di.qsp.cache;
ca.setup ([dir:"/var/cache/qsp"]);       / optional: keep results on disk as well as in memory
.z.pg:.z.ps:ca.wrap {[x] gw x};
ca.watch[];                              / optional: track dependencies, with di.state
.z.ts:{[x] ca.check[]}; system"t 10000";
qsp.serve p;
```

If your gateway takes queries in its own call shape, adapt them in the evaluator, e.g.
`{[x] gw(`.gw.sync;`hdb;x 1)}`.

The tree qsp hands its evaluator has the user's row filters and columns in it, and its clock and
user as literals. So the md5 of a tree matches another tree's only when both read the same rows.
That makes it a safe key: two users with the same access share results, and users with different
row filters never share anything.

**What can be cached.** A query, or a part of one, is cached when it reads only partitioned tables
and names no `.z` value. Reference tables, which change, are always read again.

**How a query is answered.** Results are looked up in memory, then on disk at
`dir/<first 8 hex of the md5>/<the rest>`:
- **A hit** never reaches the gateway.
- **Every part already kept** (a script's steps, run just before) means the query is answered in
  the qsp process, by evaluating only what joins the parts. A repeated query, and `(r1) lj (r2)` after
  `r1` and `r2`, make no call to the data process.
- **Anything else** goes to the gateway whole, as it would without the cache, and its result is
  kept. Results larger than `maxbytes` (50MB) are not kept. Memory is capped by `maxmem` (1GB),
  dropping the oldest results first.

Every query still gets its own audit record and receipt, cached or not.

### Keeping results current, with di.state

A result is out of date when something it depends on changes. With `ca.watch[]`, each result is
kept with fingerprints of three kinds of dependency:

| a result depends on | for example |
|---|---|
| each function its tree calls by name | a row filter's `deskof` |
| every global those functions read, to the end | `deskheads`, which `deskof` reads |
| `.Q.pv`, when a read takes a range of partitions | `date within 2026.10.01 2026.10.31` gains a day with each new partition; `date=d` and `date in ...` do not |

- **Fingerprints are di.state's**: type, count, attribute, serialised size and md5.
- **They are taken where the query runs.** The cache sends the gateway a small self-contained
  function (`ca.depfp`) through the same evaluator, so the gateway fingerprints its own
  `deskheads` and needs nothing installed.
- **`ca.check[]` takes the fingerprints again** and compares them with di.state's `diff`. It
  returns di.state's report of what changed, plus the keys evaluated again and the keys dropped.
  A changed result is evaluated again, up to `maxrefresh` (100) per check; the rest are dropped.
- **A result read from disk is checked before it is used.** So a restart never serves one whose
  dependencies changed while the process was down.

Things to know:
- **Between checks, a result in memory can be stale for up to the check interval.** Results are
  not checked on every hit, which would cost a round trip to the gateway each time.
- **Each kept result costs one extra call to the gateway**, to fingerprint its dependencies. Each
  check costs one.
- **di.state does not see a partition's data change on disk.** Its fingerprint of a partitioned
  table is of the in-memory form. Call `ca.clear[]` when a partition is rewritten, such as an
  end-of-day rerun.
- **Large dependencies are checked by size only.** A dependency over 10MB serialised gets no md5,
  as in di.state, so a change that keeps its size goes unseen.
- **Results read from disk come back with enumerations as symbols**, as results from a gateway
  always do.

The cache needs qsp's evaluator hook, so it works only with qsp as a server.

## Where each check runs

| in the qsp process, before the gateway hears of it | in the gateway | in the qsp process, after the gateway answers |
|---|---|---|
| parse; columns, rows and functions the user may read; `requirepartition`, `maxpartitions`; `mingroup`'s shape; rate limits | evaluating the tree, then `mingroup`, `maxrows` and `maxsize` on its result | the audit record; the receipt |

qsp sends the gateway its plan's `expr`: the rewritten tree wrapped in a function that bounds the
result (`bounder` in qsp's `init.q`), which uses nothing of qsp. So a result over `maxrows` is
refused in the gateway and never sent back. With the cache, the bounds are applied in the qsp
process instead, so that the query's parts are kept as they would be alone.

A query the user may not run never reaches the gateway. Checked against the example, permission
refusals (`columns.unknown`) and full scans (`partition.fullscan`) are both answered by the qsp
process.

## What to know before using it

- **`maxrows` and `maxsize` limit the result, not the work.** The gateway checks them on its
  result, so it has run the whole query by then (and with the cache, sent it back). Use
  `requirepartition` and `maxpartitions`, which are checked first, to bound how many partitions a
  query reads. Bound everything else at the gateway, with its own `-T` timeout and `-w` memory
  limit.
- **Keep the partition list current.** qsp's partition checks read `.Q.pv` in its own process. If
  it is empty, they pass every query without saying so. Fetch it again whenever the gateway gains
  a partition, for example at end of day.
- **`brief` and `estimate` read through the gateway.** `brief`'s dates, time ranges and code
  values, and `estimate`'s row counts, go through the same evaluator as a query. So they reach
  the data process, and count in `.gw.n`. `precheck`, which runs `estimate` before every query,
  works too, at the cost of one count query to the gateway per read.
- **Define the policy's functions on the gateway too.** The rewritten tree calls them by name. A
  row filter such as `desk in deskof qsp.USER` reaches the gateway as `(`deskof;,`cash_head)`. So
  the q a policy names (its `defs.q`) must also be loaded in the gateway.
- **The qsp process becomes the enforcement point.** Its login to the gateway can read every
  table. The gateway should accept that login only from the qsp host, and users must not be able
  to reach the gateway directly.
- **One query at a time.** The qsp process waits for the gateway on each query, so queries queue
  there, and none runs faster than the gateway answers. An estate that needs queries side by side
  runs a compiler with executors instead ([estate.md](estate.md)), which waits on nothing.
