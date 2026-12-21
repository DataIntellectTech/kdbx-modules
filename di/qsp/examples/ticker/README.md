# The ticker estate: a production testbed

A vanilla kdb+tick stack (`~/projects/ticker`) with a qsp policy over its tables, for the design
in [docs/production.md](../../docs/estate.md). Its data is spread the way a real estate's is:
tables split across two RDBs, history in an HDB, a gateway that routes by date, and live analytics
on a real-time subscriber.

| process | port | holds |
|---|---|---|
| tp | 5010 | the tickerplant: `quote`, `trade`, `orders`, `routes`, `execs` |
| rdb1 | 5011 | today's `quote`, `trade` |
| rdb2 | 5016 | today's `orders`, `routes`, `execs` |
| eod | 5017 | the end-of-day writer: one RDB writes at a time, then the HDB reloads |
| hdb | 5012 | earlier days of all five, and `coverage` |
| reference | 5018 | `code/reference.q`: `instruments`, `clients`, `venues`, `algos`, small and in memory |
| gw | 5013 | the ticker's gateway: `getData` routed by date; `` (`query;proc;q) `` passed to rdb1, rdb2 or hdb |
| tca | 5014 | `blotter[]`, `isReport[]`, `spreadAnalysis[]`, `fillRates[]`, `markouts[]` over today |
| feed | 5015 | simulated market data and an agency execution engine |

| file | |
|---|---|
| `run.sh` | starts the stack: the ticker's `bin/run.sh` without `rlwrap` |
| `backfill.q` | writes history into the HDB, as the feed and end of day would have |
| `policy/` | the qsp policy: logical tables, roles, terms, tests |
| `catalogue.csv` | where each logical table's rows live: which process, which days, which executor |
| `compiler.q` | the compile service: qsp with the policy and catalogue, no data, plan keys per executor |
| `gw-exec.q` | the ticker's gateway with qsp's `estate/exec.q` loaded, so the ticker repository is left as it is |

## The demo, in one go

Everything a demo needs is in this directory - the logins, the plan key the compiler seals with and
the receipt key that signs receipts - so it runs from a clone with nothing to set up:

```sh
export TICKER=~/projects/ticker
di/qsp/examples/ticker/run.sh             # the ticker stack, if it isn't up
q di/qsp/examples/ticker/backfill.q -q    # its history, if the HDB is empty
di/qsp/examples/ticker/demo.sh            # the compiler (5020) and the gateway that runs its plans (5023)
```

```q
h:hopen `:localhost:5020:gateway:demo
h(`.qsp.api;`estate)                       / what each process holds
h(`.qsp.execasr;"select n:count sym by sym from trade where date=",string .z.D;`trader1)   / qsp refuses .z.D in a query: give the date
```

| file | for |
|---|---|
| `ticker-users.txt` | the logins: `gateway` (a client such as agenticq) and the policy's people - `trader1`, `trader2`, `tca1`, `tca2`, `delayed1`, `llm1`, `comp1` - every password `demo` |
| `keys/plans/gw/` | the plan key: the compiler seals each plan with it, the gateway runs only what it seals |
| `keys/receipts/` | the receipt key, named by `receiptkeys` in `policy/config.csv`: every receipt is signed (its `kid` and `sig`) |
| `demo.sh` | starts both in screen sessions (`screen -r compiler`, `screen -r gw-exec`); `demo.sh stop` stops them |

**A demo only.** The passwords are `demo` and the keys are in the repository, so anyone with it can
log in as anyone and sign plans and receipts as this compiler. For anything real, make keys outside
the repository (`qsp.newreceiptkey`, and the compiler makes a plan key in its `-keys` directory),
keep them readable by the service's account alone, and give each login a real password.

## Run it

```sh
export TICKER=~/projects/ticker
di/qsp/examples/ticker/run.sh                          # all eight, in screen sessions
q di/qsp/examples/ticker/backfill.q -q                 # the 5 weekdays before today
$TICKER/bin/stop.sh                                         # stop them all
```

`backfill.q` takes `-days N` and `-seed S`, and rewrites the same partitions on every run (each
day is seeded, so it's the same data). It tells the HDB on 5012 to reload. A day holds about
100,000 quotes, 16,000 market trades, 300 parent orders (two events each), 15,000 route events and
5,500 fills, at local times 09:30 to 16:00.

```q
gw:hopen 5013
gw(`getData;`tbl`syms`start`end!(`trade;`AAPL;.z.D-7;.z.D))   / history from the HDB, today from rdb1
```

## The production path: compiler, gateway, agenticq

No qsp in the data path ([docs/estate.md](../../docs/estate.md)). The compiler holds the policy
and the catalogue, and has the gateway run what it seals. A client - agenticq, or any q process -
sends the compiler a query as it would any qsp, and gets the answer back the same way.

Each in its own terminal, from the repository root. Give the key directory in full in each: a
shell variable set in one terminal is empty in the next, and `exec.q` will not start without keys.

```sh
# 1. the compiler: makes ~/.qsp/plan-keys/gw/<kid>.key if there is none; -audit keeps every
#    decision as a JSON line. EXEC_PASS: its login's password at the gateway
q di/qsp/examples/ticker/compiler.q -p 5020 -keys ~/.qsp/plan-keys -exec gw=localhost:5023 \
  -U ~/.qsp/compiler-users.txt -audit ~/.qsp/audit.jsonl

# 2. the gateway with exec.q, from the ticker's code directory: plans only from the compiler's login
cd ~/projects/ticker/code && q ~/projects/qsp-mod/di/qsp/examples/ticker/gw-exec.q \
  -p 5023 -plankeys ~/.qsp/plan-keys/gw -agents qsp

# 3. agenticq, pointed at the compiler as its gateway login (agenticq's README)
```

The compiler asks each process what it holds through the gateway, as async plans it seals
(`exec.q`'s `planasync`): the answer comes back as a message, so neither the compiler nor the
gateway waits on a busy process. Each reports its dates, memory (`.Q.w`), `\T` and `\s` every 30
seconds, and its table rows - the HDB's per partition, counted once each by `.Q.cn` - at start,
when the HDB gains a date, and every 10 minutes elsewhere. It asks every 2 seconds until a process
first answers, so the processes can start in any order and an end of day is picked up. `estimate`
is made from these reports and asks nobody anything: `select from quote` over a week is too big
before it is sent, and `by date, sym` over three days is 24 rows. `(`.qsp.api;`sources)` lists
the reports. Today is the day
the RDB holds, every earlier day the HDB's, and `brief` tells each user the dates they can see.
To see it all, as the gateway login:

```q
h:hopen `:localhost:5020:gateway:
h(`.qsp.api;`estate)    / table, source, rows, via, earliest, latest, dates, read
```

Port 5023 runs beside the ticker's own gateway on 5013. To use 5013 itself, stop it and start
`gw-exec.q` there, or add `\l .../exec.q` as the last line of the gateway's own script. Every query then goes:

1. A client sends the compiler `(`.qsp.execasr;query;user;ctx)` as a gateway login. The compiler
   rewrites the query as the user, runs the filters' lookups (`clientsof` from `defs.q`), and
   splits it by the catalogue: today to `rdb1` or `rdb2`, earlier days to `hdb`. Then it seals it
   with the `gw` key.
2. The compiler sends `(`planasync;id;plan)` to the gateway as `qsp`. `exec.q` checks the seal,
   the expiry and that it hasn't run, and hands the parts to the gateway's own routing. The bounds
   travel in the plan: a result over `maxrows` is refused on the RDB or HDB, and never sent.
3. The compiler finalizes the attested result, issuing the receipt and recording the decision (a
   refusal at the gateway is recorded as failed), and answers the client - by deferred response,
   so it serves others while the gateway works.

A query over several processes is planned as steps: each part that reads from one process is a
plan of its own, run there, all at once, and the compiler joins their values with the plan's glue. The steps
are bounded by maxrows and maxsize like any result.

### Queries across processes, as trader1

Each runs its parts where their rows are and is joined by the compiler (steps and glue). `lj` chains
run right to left in q, so bracket them from the left.

```q
/ reference only: the clients trader1 covers (C1, C2)
select from clients
/ today, rdb2 + reference: fills by lit/dark and client
select nfills:count execId, qty:sum qty by venueType, client from (((select venue, orderId, execId, qty from execs where date=2026.11.25) lj select by orderId from select orderId, clientId from orders where date=2026.11.25) lj select venueType:last venueType by venue from venues) lj select client:last name by clientId from clients
/ two days, hdb + rdb2 + reference: fills and notional by day and client
select nfills:count execId, notional:sum qty*price by date, client from ((select date, orderId, execId, qty, price from execs where date within 2026.11.24 2026.11.25) lj select by orderId from select orderId, clientId from orders where date within 2026.11.24 2026.11.25) lj select client:last name by clientId from clients
/ today, rdb1 + rdb2 + reference: my share of market volume, lit and dark
select market:sum market, mine:sum mine, sharePct:100*(sum mine)%sum market by venueType from ((select market:sum size by venue from trade where date=2026.11.25) lj select mine:sum qty by venue from execs where date=2026.11.25) lj select venueType:last venueType by venue from venues
/ yesterday, hdb + reference: new orders as % of ADV by sector
select norders:count orderId, avgPctAdv:avg 100*qty%adv by sector from (select sym, orderId, qty from orders where date=2026.11.24, status=`NEW) lj select sector:last sector, adv:last adv by sym from instruments
/ two days, hdb + rdb2 + reference: slippage against arrival by algo
select nfills:count execId, slipBps:avg 1e4*(price-arrivalPx)%arrivalPx by date, algoName from ((select date, orderId, execId, price from execs where date within 2026.11.24 2026.11.25) lj select by orderId from select orderId, algo, arrivalPx from orders where date within 2026.11.24 2026.11.25) lj select algoName:last name by algo from algos
```

Refused, with what to write instead (kind `shape`):

| asked | refused as | write instead |
|---|---|---|
| `select ... from execs where date=d, sym in exec sym from instruments where sector=`Technology` | `plan.subselect` | `(select sym, execId from execs where date=d) ij select by sym from instruments where sector=`Technology` |
| `select n:count execId by sym from execs where date within (yesterday;today)` | `plan.split` | `select n:count execId by sym from (select sym, execId from execs where date within ...)`, or group by date as well: `by date, sym` |

**The gateway's own security.** `exec.q` holds the agent's login to signed plans and leaves the
rest of the gateway as it is, so the gateway is assumed secured as it would be anyway: it
authenticates its clients (`-U` or `.z.pw` - without it a client can claim the agent's login,
or any other), and the RDBs and HDB accept only the gateway. The ticker as checked out runs
without either, which is fine on one machine and nowhere else.

**What a receipt proves.** The gateway answers each plan with its result attested - the result,
its SHA-1, and an HMAC under the plan's key - and the compiler checks that before it issues the
receipt; for a plan of steps it evaluates the glue itself on the steps' attested results. A
receipt is for what the gateway returned, whatever passed it on.

## The policy

| role | users | reads |
|---|---|---|
| `trader` | trader1 (clients C1, C2), trader2 (C3) | all market and reference data; orders, routes, fills and `clients` rows of the clients they cover (`coverage`) |
| `tca` | tca1, tca2 | everything except `clientId` and `clients` |
| `delayed` | delayed1 | `trade` and `quote`, nothing from the last 15 minutes; `instruments`, `venues` |
| `research` | llm1 | history only (nothing from today); execution data without `clientId`; `instruments`, `venues`, `algos` |
| `compliance` | comp1 | everything, and `coverage` and every client |

`tca` and `compliance` may save results (`exportgroup`: `exporters`). The gateway login is
`gateway`. Terms: `vwap`, `quoted_spread`, `effective_spread`, `implementation_shortfall`,
`markout`, `fill_rate`, each parameterised and run against the HDB.

Check it, and run its 29 tests against the backfilled HDB with the clock fixed at
2026.11.24 12:00:

```sh
P=$PWD/di/qsp/examples/ticker/policy
q ../qsp-mod/di/qsp/bin/policy.q -dir $P -init $TICKER/data/hdb $P/testclock.q -test -q
```

`defs.q` loads with the policy. It holds the clock and `coverage`, who covers which clients:
entitlement data, reviewed like a grant, and copied into the HDB by `backfill.q` for compliance to
read. A trader's fills are found through their orders, by a sub-select in the filter that reads the
same day's orders, so nothing in `defs.q` reads the data.

The tests' dates are the backfill's default days. After a backfill on a later date, move them.

**The clock is local time.** The tickerplant stamps `time` as a local time of day (`.z.N`).
qsp's default clock is UTC (`.z.p`), which on a New York machine would put the delayed role's
cutoff five hours late. `config.csv` sets `clock,fn:tickerclock` (`defs.q`), which is `.z.P`.
