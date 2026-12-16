# di.dataaccess

The **query-normalisation / `getdata` layer** over the gateway. It solves the classic
kdb+tick problem that the **RDB has no `date` column** (it's in-memory; `date` is only a
*virtual* partition column on the HDB), so a query like `select … by date from trade` works on
the HDB but breaks on the RDB. `getdata` takes a **structured, time-ranged** request, routes it
across the time-partitioned backends, **builds a valid per-backend query** (normalising `date`),
scatters the shards, and **map-reduces** the results back to the client.

Modelled on kdbx-modules `feature-dataaccess` (early WIP) but rebuilt — see the header of
`dataaccess.q` for the three substantive differences (functional-qSQL building vs string
rewriting; `execqueryto` local dispatch vs the branch's broken `.z.w` reply path; real
map-reduce vs a bare `raze`).

## Dependencies

- **Hard** (`use`): `di.asyncdispatch` (dispatch), `di.serverselect` (which servertypes are
  live). Both are **shared** with di.torq.proc.gateway (idempotent `use`), so getdata dispatches through
  the gateway's already-registered servers and callbacks.
- **Injected** (`init` deps dict): `log`, `timer` (required) + optional `partitions`,
  `timecolumn` (default `` `time ``), `partitioncolumn` (default `` `date ``), `instrumentcolumn` (default `` `sym ``), `cp`,
  `requestkeeptime`, `resultcallback`, `eodtime` (see The roll), `schemas` (see `setschemas`).

## `getdata[dict]` and `getdatafull[dict; postback; timeout; sync]`

`getdata` takes one dictionary (it previously took five arguments; `by` and `aggs` are now the `grouping` and
`aggregations` keys). `postback`, `timeout` and `sync` stay arguments of `getdatafull`.

| key | required | type | meaning |
|---|---|---|---|
| `tablename` | yes | symbol | |
| `starttime`, `endtime` | yes | timestamp or date | the time range, `starttime<=endtime`. A date start is the start of that day, a date end its last nanosecond, as TorQ |
| `grouping` | no | symbol or list | grouping columns. `` `date `` is **normalised per backend**: the HDB uses its native `date` column; the RDB derives it from `<timecolumn>` (see The roll). Ignored without `aggregations` |
| `aggregations` | no | `(out;fn;incol)` triple or list | e.g. `` ((`cnt;`count;`i);(`vol;`sum;`size)) `` (not TorQ's dict format). `fn` in `` `count`sum`min`max`avg`wavg`vwap ``; for `wavg`/`vwap` the `incol` is a `(weight;value)` pair, e.g. `` (`vw;`vwap;`size`price) `` |
| `columns` | no | symbol or list | columns to return, in that order; all if absent. Not with `aggregations`. A requested `` `date `` is derived on the RDB |
| `filters` | no | dict | `` `col!conditions ``: see below |
| `ordering` | no | pair or list of pairs | `` `desc`price `` or `` ((`asc;`sym);(`desc;`price)) ``; the first pair is the primary sort |
| `sublist` | no | short, int or long | `n` keeps the first `n` rows, `-n` the last `n`, after ordering |
| `instruments` | no | symbol or list | `` `AAPL `` or `` `AAPL`GOOG ``: a filter on the instrument column, straight after the partition filter |
| `instrumentcolumn` | no | symbol | the column `instruments` filters, e.g. `` `src ``; defaults to the `instrumentcolumn` setting |
| `timebar` | no | `(size;unit;column)` | `` (10;`minute;`time) ``: group by `column` in buckets of `size` units, `unit` one of `` `nanosecond`timespan`microsecond`second`minute`hour`day ``. Needs `aggregations` |
| `freeformwhere` | no | string | `"sym=`AAPL, price within 60 85"`: where conditions, after `filters` |
| `freeformby` | no | string | `"sym:sym, source:src"`: a by clause, not a dictionary |
| `freeformcolumn` | no | string | `"sym,time,mid:0.5*bidprice+askprice"`: a select clause. Not with `aggregations` |

```q
neg[gw](`.gw.getdata;`tablename`starttime`endtime`columns`filters`ordering`sublist!(`trade;.z.d-1;.z.p;`sym`price;
  enlist[`sym]!enlist(in;`AAPL`MSFT);enlist(`desc;`price);10)); gw[]
```

**Filters** are ANDed (across columns and within one column) and added to each shard's where clause before any
aggregation. The where order is TorQ's: the HDB's partition filter, then any condition on the instrument column (from
`instruments`, `filters` or `freeformwhere`, so the HDB's `p#sym` is used), then the time range, then the rest.
A condition is `(op;value)` or `(not;op;value)`: `= ~ <> < > <= >=` take one value, `in` a list, `within` two, `like` a
pattern; `not` only before `in`, `within`, `like`. A `date` filter follows the same HDB/RDB rule as `columns`.

**Timebar and free-form.** The by clause is TorQ's: timebar, grouping, freeformby, with `date` and the instrument
column moved first. Grouping counts only with `aggregations`, `freeformcolumn` or `freeformby`. Each free-form string is
parsed once, at the input checks. On the RDB a `date` in it becomes the time column's date, as `columns`; a
`` `date `` literal is left alone. A timebar bucket split across the RDB and HDB is recombined like a grouping column.

**Ordering and sublist** run once on the merged result, so RDB and HDB rows sort together (TorQ sorts per backend). Ordering
columns must be in `columns`, or be by keys (grouping, the timebar column, freeformby names) or aggregation names, or
freeformcolumn names; a keyed result stays keyed.

**Input checks** run before routing, with TorQ's wording. Names are checked against `schemas` (see Limits). A rejected request is answered `"error: <message>"` (via `postback` if given); with `sync=1b` the caller's call signals `"error: <message>"`.

### How it normalises + map-reduces
1. **Route** (`getrouting`): clip `[starttime;endtime]` against the `partitions` coverage table
   (one shard per registered servertype, non-overlapping ranges). If a shard's type has no server up, the request
   is answered with TorQ's `"error: the following requested servers are currently inactive: ..."` before it is sent.
2. **Build** (`buildshardquery`, then `addoptions`): a **functional** select `?[t;wc;b;a]` per shard — a `within`
   time filter (after a partition-column filter on the HDB so kdb prunes partitions) and the **shard-level**
   aggregation (e.g. `count`); `addoptions` then adds the other where conditions, the date-normalised `by` and the
   selected columns.
3. **Scatter**: one `di.asyncdispatch.execqueryto[0Ni;…]` per shard (local mode → replies come
   back to the root-published `.dataaccess.shardresult`, not the end client).
4. **Reduce** (`checkresults`): once all shards are in, unkey + `raze` them (`mergeshards`: on a plain select across
   HDB and RDB, the RDB rows get `date` as the first column and the HDB's column order is kept, whichever shard replies
   first) and re-group on the
   by-keys applying each agg's **reduce** fn — so grouped aggregates recombine correctly instead of
   double-counting. Aggregates that can't be recombined from their own shard value are split into
   **components** (`aggspecs`): `avg` → per-shard `sum` + non-null `count`, recombined as
   `(sum sums)%(sum counts)`; `wavg`/`vwap` → per-shard `sum(w*c)` + `sum(w)`, recombined as
   `(sum nums)%(sum dens)`. `count`/`sum`/`min`/`max` are single-component (`sum`/`sum`/`min`/`max`).

## Partition coverage

```q
partitions:([] servertype:`rdb`hdb; coverfrom:(`timestamp$.z.d; -0Wp); coverto:(0Wp; -1+`timestamp$.z.d))
```
`coverfrom`/`coverto` are timestamps (`-0Wp`/`0Wp` for open ends); **keep them non-overlapping**
or a slice is double-counted. di.torq.proc.gateway builds this from `.z.d` at init (rdb = today onward,
hdb = before today) and **refreshes it at rollover** by calling `setpartitions[parts]` from its EOD
`reloadend` handler — after the wdb has moved the just-ended day's partition into the hdb, `.z.d`
has advanced, so the rolled day now correctly routes to the hdb instead of the rdb (which dropped it).

## The roll

By default a partition is a calendar day: partition D holds D 00:00 up to D+1 00:00. Given `eodtime`, a dict of
di.eodtime's `getpartition` and `getpartitionstart` (di.torq.proc.gateway passes it), partitions follow
the tickerplant's roll, its `rolltimezone`, `datatimezone` and `rolltimeoffset`, as TorQ's dataaccess does with
`.eodtime.getday` and `.tz`:

- the hdb reads the partitions `getpartition` gives the shard's start and end, as TorQ's `partitionrange`;
- the rdb derives `date` as `` `date$time+s `` in the query, `s` the shard's partition date less the time it starts
  (the tree is unchanged when `s` is `0D`), and a shard result's `date` is `getpartition` of each row;
- a date `starttime` or `endtime` is a calendar day, as TorQ, whatever the roll: with a 03:12 roll, date D reads
  partitions D-1 and D.

Times, `starttime` and `endtime` included, are on the data clock (see di.eodtime). Open ends (`-0Wp`/`0Wp`) keep `` `date$ ``. One roll applies to every table, where TorQ reads it per table from
`tableproperties.csv`.

## `getdatato[clienth; dict; postback; timeout; sync]` and `erroropen[msg]`

`getdatato` is `getdatafull` answering `clienth` rather than `.z.w`, for a caller replaying a request later (the
gateway, holding a getdata through an EOD reload). A sync caller must already have deferred its reply with `-30!`.
`erroropen` sends `msg` as an error to every open request with more than one shard and finishes it, e.g. at an EOD
`reloadstart`. Late shard results are dropped.

## `setpartitions[parts]`

Swap the routing coverage table at runtime (same-shape table as above; columns validated). Published
as a module export; di.torq.proc.gateway calls it at EOD `reloadend`. Call it yourself if your stack rolls
partitions on a schedule the gateway doesn't drive.

## `setschemas[s]`

Swap the table!columns getdata checks names against (`(::)` when a table's columns are unknown). Also an `init`
option, `schemas` (default `()!()`); di.torq.proc.gateway sets it with the partitions.

## Scope / deferred

- **In**: `count`/`sum`/`min`/`max`/`avg`/`wavg`/`vwap` (all map-reduce correctly across shards);
  `` `date `` + plain grouping columns; `filters`, `columns`, `ordering`, `sublist` and input checks; rollover refresh of
  `partitions` (`setpartitions`, driven by the gateway at EOD).
- **Attribute routing**: di.dataaccess routes from the `partitions` table it is given; di.torq.proc.gateway builds
  that table from the dates its backends advertise through `.proc.getattributes`, and the `schemas` from the
  tables and columns they advertise there.
- **In** too: `instruments`, `timebar` and the free-form options, as TorQ.
- **Deferred**: TorQ's `timecolumn`, `renamecolumn`, `postprocessing`, `join`, `procs`, `getquery`, `dryrun`,
  `optimisation`, the remaining aggregations (`cor`, `cov`, `dev`, `distinct`, `first`, `last`, `med`, `prd`,
  `sumsq`, `var`, `wsum`), and its dict form of `aggregations`.

### Limits

- As TorQ, a table not in `schemas` is refused, and a typed or free-form name must be a column, `i` or the partition
  column (`instrumentcolumn` only when the request passes it or `instruments`). With no schemas nothing is checked,
  and with `(::)` only the table. Free-form strings may use a column's fields and foreign keys (`time.minute`,
  `sym.name`): the column is checked. Typed parameters take plain column names.
- No type checks or table allowlist (TorQ's `tableproperties.csv`), and a column only some backends hold errors on
  the others.
- Free-form strings may only call TorQ's operators and aggregations, arithmetic, `xbar`, `$` and `enlist`, each named
  directly, and may name no dotted global other than `.z.d` and `.z.p` (additions to TorQ). Filter values are data:
  functions are refused, and lists are passed as values. Aggregation input columns are symbols.
- Free-form results without `aggregations` are razed, as TorQ: a group in both the RDB and HDB comes back twice.
- A one-item `instruments` list uses `in` (TorQ's `=` signals `'length`).
- `xbarfunc` is sent to the backends inside the query; TorQ builds it on each backend.

`avg` uses a non-null count denominator to match q's null-ignoring `avg`; `wavg`/`vwap` follow the
`sum(w*c)%sum(w)` definition (nulls drop consistently across numerator and denominator).

## Testing

`test.csv` (k4unit) covers the dependency contract + export surface + that init publishes its
local-postback entry points. The functional query-building, date normalisation and map-reduce
recombine are validated directly, and the full **client → getdata → per-backend normalised
shards → map-reduce** flow across a live rdb+hdb is proven in the TorqX-POC end-to-end.

```q
q)k4unit:use`di.k4unit
q)k4unit.moduletest`di.dataaccess
```
