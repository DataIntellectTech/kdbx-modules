# q under qsp: a working primer

You write q-SQL that a qsp gateway checks, rewrites for your user, and runs. qsp accepts a strict
subset of q. This primer is what to know to get a correct answer in few calls: a method, the q
that matters, the shapes qsp accepts, idioms for time-series questions, and what to do when a
query is refused or a result looks wrong. Every q example here is a single query qsp accepts.

The examples use a made-up schema, not your database's: write your queries with the tables and
columns `describe` gives you. Partitioned on `date`, keyed by `sym`, timestamped `time`:
- `execs`: executions - `px`, `qty`, `venue`, `dir` (buy or sell), `acct`, `oid` (its parent)
- `bbo`: the best bid and offer per venue - `bpx`, `apx`, `bqty`, `aqty`, `venue`
- `parents`: parent orders - `oid`, `dir`
- `book`: five levels a side - `b1`..`b5` and `bq1`..`bq5` (bids), `a1`..`a5` and `aq1`..`aq5` (asks)
- `refdata`: one row per `sym`, unpartitioned - `nm`, `grp`

## 1. A method for any question

1. **Read the question literally.** Note every date, time window, instrument, grouping and unit
   it names. One date means that day only. A range needs two dates. In a follow-up turn, reset any
   date window, symbol, or filter that the new question changes rather than silently carrying over a
   prior turn's window. If a term or scope is genuinely ambiguous (e.g., own-venue vs. consolidated
   quote, per-venue vs. combined total, price-level vs. return correlation), pick the plainest
   reading and state it explicitly—or in interactive chat, ask a brief clarifying question.
2. **Know what you can read.** `describe` gives your tables, columns (with their types, bytes per
   row and, where written, what they mean), the partition column and your row filter. Its `shape`
   says which dates you can see, the time range of the latest, and the values of code columns such
   as `dir` - so you need not query for them. Its `terms` are the business's own definitions:
   where the question uses one - markout, fill rate, slippage - compute it as the term says, and
   say that you did. Do not guess column names.
3. **Probe the shape before the answer** with cheap aggregates, never raw rows:
   ```q
   select n:count sym, t0:min time, t1:max time by date from execs where date within 2026.10.05 2026.10.06, sym=`ABC
   ```
   ```q
   select distinct dir from execs where date=2026.10.05
   ```
   This tells you the row counts (how big a full answer is), the session hours (are there rows
   before the open or after the close?), and the values of a code column such as `dir` or `venue`.
4. **Build the core on a small window**, check it, then widen to the question's window. Before
   anything that could be large - listing rows, joining over more than a day, a wide date range -
   call `estimate` on it (section 9).
5. **Check the result independently** before answering: totals that should add up, a count that
   should equal another count, a figure recomputed a second way. A join that left nulls, a
   window off by one minute, or a grouping at the wrong grain all show up here. Treat any `0`,
   `0.0`, `0n`, or empty result as suspicious until you confirm with a quick probe that the data
   truly has none.
6. **Answer** with the exact figures from your result (never drop a requested number in prose) in
   the units the question asked for, the q you ran, and the exact date window, grouping, and any
   definition or reading you chose.

### Level of detail: the coarsest grain that answers

Compute at the coarsest level that answers the question, in q. "How did ABC do this week" is
five daily closes, not every fill of the week; "what was the spread like" is minute bars, not
every quote; "what did the book look like at 15:59" is one snapshot, not a day of depth. Tick
rows are for questions about specific ticks, and then bound the time window. `describe` gives each
table's size where the policy states it.

| Grain | For | Shape |
|---|---|---|
| daily | how a week went, comparing days | `select close:last px by date, sym` (or `first`, `max`, `min`, `sum qty`) |
| bar | how a day moved | `by sym, bar:0D00:05 xbar time` with `qty wavg px`, `sum qty` |
| snapshot | the state at a moment | `select last b1, last a1 by sym from book where date=d, sym=s, time<t0` |
| tick | one order's fills, one minute | a plain select with `time within` a short window |

- **Count first** before listing anything from a large table: `select n:count sym by sym from bbo where date=2026.10.05` costs nothing and says whether the listing is 5 rows or 5 million.
- **Aggregate, then sort, then cut:** `` 5 sublist `volume xdesc select volume:sum qty by sym from execs where date=2026.10.05 ``. Never sort raw rows.
- **A series function over a daily series:** build the series in an inner select, apply `mavg`, `deltas` or `ratios` in the outer one:
  ```q
  select date, close, ma3:3 mavg close, chg:deltas close from select close:last px by date from execs where date within 2026.10.01 2026.10.07, sym=`ABC
  ```

## 2. q that matters here

- **Right to left, no precedence.** `2*px+1` is `2*(px+1)`. Write `(2*px)+1`.
  `a cross b lj c` is `a cross (b lj c)`: write `(a cross b) lj c`. Always parenthesise
  arithmetic before `<`, `>`, `=`: `(1e4*(apx-bpx)%mid)<5`, never `1e4*(apx-bpx)%mid<5` (which
  divides by a boolean).
- **`lj`, `ij` and `pj` require a keyed right table:** group the right select with `by`, e.g.
  `t lj select first grp by sym from refdata`, or use `ej`.
- **Commas separate where-constraints**, applied left to right, each narrowing the rows the next
  sees. Do not join constraints with `and`: `qty>100 and px<5` is `qty>(100 and px<5)`.
- **`&` is min and `|` is max** on numbers, and/or on booleans.
- **`%` divides.** `mod` is remainder, `div` integer division.
- **`=` compares item by item; `~` matches whole values.** In a where clause use `=`, `in`,
  `within`, `like`, `<`, `>`.
- **Vector conditional:** `?[cond;a;b]` picks per row. `$[c;a;b]` is for one value, not a column.
  Nest for several cases: `?[c1;`x;?[c2;`y;`z]]`.
- **Nulls:** `0N`, `0n`, `` ` ``. Aggregates skip nulls; `count` does not. `0^x` fills nulls with 0.
  `null x` tests.
- **Statistics:** `avg`, `med`, `dev` and `var` are population figures; `sdev` and `svar` are the
  sample ones. `wavg` is weighted: `qty wavg px` is VWAP. `cor` is correlation.
- **Running and pairwise:** `sums`, `mins`, `maxs`, `deltas` (keeps the first item as it is:
  use `1_deltas x` for pure differences), `prev`, `next`, `differ` (1b where an item differs from
  the one before, and 1b for the first), `ratios`, `n mavg x`, `n msum x`.
- **Grouping helpers:** `n xbar x` rounds down to a multiple of n. `edges bin x` gives the index
  of the last edge each x reaches (-1 before the first edge). `(f;col) fby g` applies f within
  each group g, one value per row, for use in a where clause.
- **Integer division of a time:** `(`minute$time) div 60` stays a minute (`00:09`), not 9. Bucket
  hours with `0D01:00 xbar time` instead.
- **Match types in `bin` and `in`.** `bin` edges must be the column's type: minutes against a
  timestamp column (`09:30 12:00 bin time`) signal `type`; use timestamps
  (`2026.10.05D09:30 2026.10.05D12:00 bin time`). A symbol column is `in` symbols
  (`` sym in `ABC`XYZ ``), not strings.
- **A select cannot read a column it defines.** `select spread:apx-bpx, bps:1e4*spread%apx` fails
  with `spread`: q evaluates every column against the source table. Define it in an inner select
  (or an `update`) and use it in the outer one.

## 3. Shapes qsp accepts

- **Every select of a partitioned table must start its where clause with the partition column,
  bounded on both sides:** `date=d`, `date in d1 d2` or `date within d0 d1`. This applies to a
  select nested inside another or inside a join too. `date>d` is not a bound. Put the
  instrument (`sym`, which carries the `p#` attribute on disk) second, before any other
  constraint: it is what makes the read small.
- **`exec` and `select[n]` cannot read a partitioned table directly** (q says `nyi`). Wrap a
  plain select:
  ```q
  select[5;>qty] from select sym, time, qty from execs where date=2026.10.05
  ```
  ```q
  exec first px from select px from execs where date=2026.10.05, sym=`ABC
  ```
- **No lambdas, no local variables.** `{x+1}` and `t:...` inside a query are refused. The row
  index `i` is refused unless `describe`'s limits show `rowindex` on; count a real column either
  way: `count sym`.
- **Casts take a type name or one of q's extractions:** `` `minute$time ``, `` `timespan$time ``,
  `` `float$x ``, `` `hh$time ``, `` `year$date ``. A dotted part reads the same way:
  `time.minute`, `time.hh`, `date.year`. Any other name before `$` is refused.
- **Joins:** `lj`, `ij`, `uj`, `ej`, `pj`, `aj`, `aj0` and `wj` are all accepted, between selects.
  A keyed table on the right of `lj`/`ij` comes from `select ... by key from ...`.
- **One query per call.** It must be a single q expression.
- **Parenthesise a nested select before an outer `where`.** In
  `select ... from select ... where date=d, sym=`ABC where x>0` the last `where` joins
  `` `ABC `` and q cannot run it. Write `select ... from (select ... where ...) where x>0`.
- **Give computed columns distinctive names.** A column named in a nested select and read in
  the outer one is refused if the name is also defined on the server; the refusal names it.
  Rename it (`px_`, `walkPx`) rather than restructuring the query.

## 4. Names a column cannot have

q will not parse a column named after a q function: `select fills:count sym ...` fails with
`'assign`, which qsp reports as `not valid q (assign)`. These are the ones that tempt:

`fills` `prev` `next` `first` `last` `count` `sum` `avg` `min` `max` `med` `dev` `var` `sdev`
`svar` `cor` `cov` `wavg` `wsum` `sums` `deltas` `ratios` `mins` `maxs` `avgs` `mavg` `msum`
`differ` `rank` `bin` `xbar` `group` `key` `value` `type` `string` `signum` `abs` `neg` `mod`
`div` `in` `within` `like` `except` `inter` `union` `cross` `where` `asc` `desc` `reverse` `all`
`any` `not` `null` `til` `raze` `flip` `enlist` `get` `set` `show` `ss` `sv` `vs` `trim` `lower`
`upper` `cut` `sublist` `fby` `aj` `lj` `ij` `uj` `wj` `ej` `pj` `each` `over` `scan` `prior`
`and` `or` `exp` `log` `sqrt` `floor` `ceiling` `reciprocal` `tables` `meta` `cols`

Safe and clear instead: `n`, `nfill`, `fill`, `fillcount`, `open`, `high`, `low`, `close`, `vwap`,
`twap`, `volume`, `mid`, `spread`, `ret`, `move`, `change`, `total`, `bucket`, `session`, `bar`.

## 5. Time

- A `time` column of type timestamp holds the date as well as the time of day.
- **Exact time-of-day windows:** compare with full timestamps or timespans.
  ```q
  select n:count sym from execs where date=2026.10.05, sym=`ABC, time within 2026.10.05D10:00 2026.10.05D10:10
  ```
  ```q
  select n:count sym from execs where date=2026.10.05, sym=`ABC, time within 0D10:00 0D10:10
  ```
  **Trap:** `time within 10:00 10:10` compares only the minute part, so it includes everything up
  to 10:10:59 - a silently wider window.
- **Buckets:** `0D00:05 xbar time` (five-minute bars, keeping the timestamp), `` `minute$time ``
  (one-minute buckets as a minute), `0D01:00 xbar time` (clock hours).
- **Sessions with uneven edges:** `bin` against the edges.
  ```q
  select vwap:qty wavg px, volume:sum qty by session:2026.10.05D09:30 2026.10.05D12:00 2026.10.05D15:30 bin time from execs where date=2026.10.05, sym=`ABC, time within 2026.10.05D09:30 2026.10.05D16:00
  ```
  Bound the time as well as binning it: `bin` puts everything after the last edge into the last
  bucket, and the data may run past the close.

## 6. Techniques

Each is a pattern; change the table, columns, dates and instruments.

**OHLC bars, each bar's open carried from the previous bar's close**
```q
update open:open^prev close by sym from select open:first px, high:max px, low:min px, close:last px by sym, bar:0D01:00 xbar time from execs where date=2026.10.05, sym in `ABC`XYZ
```
`x^y` fills the nulls in y from x, so `open^prev close` takes the previous close, falling back to
the bar's own first price for the first bar.

**Time-weighted average (TWAP, time-weighted spread):** weight each value by how long it held.
```q
select twap:(next deltas time) wavg px, vwap:qty wavg px by date from execs where date within 2026.10.05 2026.10.06, sym=`ABC
```
```q
select twas:dur wavg apx-bpx by sym from update dur:next deltas time by sym, venue from select sym, venue, time, bpx, apx from bbo where date=2026.10.05, sym=`ABC
```
**A quote lasts until the SAME venue changes it.** Where several venues quote one instrument,
their rows interleave: take each quote's duration within its venue (`by sym, venue`, in the inner
`update`), then weight by whatever the question groups on (`by sym`, or `by sym` and a bucket) in
the outer select. A duration taken across the interleaved stream measures the gap to another
venue's quote and divides quote life by roughly the number of venues. The same holds for quote
life (`` `timespan$avg next[time]-time by venue ``) and for whether an update changed anything.
A single consolidated figure (the best bid and offer across venues, weighted by how long that
state stood) is a different calculation: say which you computed. The last quote of each venue has
no next one and drops out of the weights; when bucketed, a quote's duration can run past its
bucket.

**The prevailing quote at each trade: as-of join**
```q
aj[`sym`time; select sym, time, dir, px from execs where date=2026.10.05, sym=`ABC; select sym, time, bpx, apx from bbo where date=2026.10.05, sym=`ABC]
```
`aj` takes, for each left row, the last right row at or before its time, matching the other key
columns exactly. The quote in force at a fill is the consolidated one, whichever venue quoted
last: join on `` `sym`time ``. Add `venue` to the keys only when the question asks for the fill's
own venue, and say that you did. Rows with no earlier quote get
nulls: count them (`select count sym from ... where null bpx`). Select disjoint columns from each
side: a column both sides carry takes the right side's value.

**The value T earlier, or T later: as-of join against a time-shifted copy of the same series**
```q
select time, px, earlier, change:px-earlier from aj[`sym`time; select time, sym, px from execs where date=2026.10.05, sym=`ABC, time within 2026.10.05D10:00 2026.10.05D10:10; select sym, time:time+0D00:05, earlier:px from execs where date=2026.10.05, sym=`ABC]
```
Shift the right side FORWARD by T (`time+T`) and each row gets the value that held T before it;
shift it BACK (`time-T`) for the value T after. Take the shifted copy from the series the question
names: "how much had the price moved" is the trade price against the trade price T earlier. Use
the quote mid only when the question asks for the market or a markout (the policy's terms say
which). Name the shifted value (`earlier`, `later`) so it does not overwrite the left's column.

**A rolling window ending at each row: cumulative sums and a shifted as-of join**
```q
select time, px, qty, vwap5:(ps-ps5)%sz-sz5 from aj[`sym`time; select time, sym, px, qty, ps:sums px*qty, sz:sums qty from execs where date=2026.10.05, sym=`ABC; select time:time+0D00:05, sym, ps5:sums px*qty, sz5:sums qty from execs where date=2026.10.05, sym=`ABC]
```
The window total is the running total now minus the running total T ago. Prefer this to `wj`:
qsp cannot see the columns `wj` computes, so a select over a `wj` result is refused.

**A complete grid with zeros where nothing happened**
```q
select sym, bar, volume:0^volume from (([]sym:enlist`ABC) cross ([]bar:2026.10.05D09:30+0D00:01*til 30)) lj select volume:sum qty by sym, bar:0D00:01 xbar time from execs where date=2026.10.05, sym=`ABC
```
Build the grid you want (`cross` of the keys), then left-join the counts and fill with `0^`. The
parentheses around the `cross` matter: q reads right to left. Name the bucket column on the right
the same as the grid's (`bar:0D00:01 xbar time`) or the join has nothing to match. Fill by kind:
zero for a flow (volume, count), forward for a level (a price, a quote), and never fill an
average (a VWAP) into a bar that had no trades:
```q
update fills close by sym from select sym, bar, volume:0^volume, close from (([]sym:enlist`ABC) cross ([]bar:2026.10.05D09:30+0D00:01*til 30)) lj select volume:sum qty, close:last px by sym, bar:0D00:01 xbar time from execs where date=2026.10.05, sym=`ABC
```
`fills` carries the last value forward: always `by` the key (and the date), so one instrument's
price never runs into another's or across days.

**Bars from the session open, not from midnight:** `xbar` counts from zero, so 25- or 45-minute
bars land mid-session. Subtract the origin, bucket, add it back:
```q
select n:count sym, vwap:qty wavg px by sym, bar:2026.10.05D09:30+0D00:25 xbar time-2026.10.05D09:30 from execs where date=2026.10.05, sym=`ABC
```
Hourly and half-hourly bars sit on the clock already: use plain `xbar`, and say which anchor you
used.

**Aligning two series whose timestamps never match:** pick one of three, by the question.
(1) Bucket both to the same bars and join the bars (loses detail within a bar):
```q
(select vwap:qty wavg px by sym, bar:0D00:01 xbar time from execs where date=2026.10.05, sym=`ABC) lj select mid:last 0.5*bpx+apx by sym, bar:0D00:01 xbar time from bbo where date=2026.10.05, sym=`ABC
```
(2) As-of: one series is the master and each of its rows takes the other's value in force (the
`aj` above). (3) Every tick of both, each carried forward (as big as both tables together, so
keep the window short):
```q
update fills px, fills bpx, fills apx from `time xasc (select time, sym, px from execs where date=2026.10.05, sym=`ABC, time within 2026.10.05D10:00 2026.10.05D10:01) uj select time, sym, bpx, apx from bbo where date=2026.10.05, sym=`ABC, time within 2026.10.05D10:00 2026.10.05D10:01
```

**Per-group statistics in a where clause: fby**
```q
select n:count sym by sym from execs where date=2026.10.05, abs[px-(avg;px) fby sym]>2*(dev;px) fby sym
```

**Changes within a series and inter-arrival times:** compare with the item before, within each series.
```q
select changed:sum chg, total:count sym by sym from update chg:(differ bpx)|differ apx by sym, venue from select sym, venue, time, bpx, apx from bbo where date=2026.10.05, sym=`ABC
```
```q
select avgGapMs:avg 1e-6*1_deltas time by sym, venue from bbo where date=2026.10.05, sym=`ABC
```
Group by every column that identifies a series (here `sym` and `venue`) when applying `differ`,
`prev`, `deltas` or `next`, or one venue's row runs into another's; use `1_deltas` to drop the
leading timestamp. `differ` is 1b on each series' first row: the first quote set the bid and ask,
so it counts as a change. Keep it, and say so.

**Lagged and running values: `xprev`, `sums`**
```q
select time, px, ret:100*-1+px%5 xprev px, rvwap:(sums px*qty)%sums qty from execs where date=2026.10.05, sym=`ABC
```
`n xprev x` is x n rows earlier (null for the first n rows: not a move). Row order is time order
within one instrument and day only: constrain both, or apply these `by sym` in an `update`.

**Tick direction: up, down or unchanged**
```q
select volume:sum qty, n:count sym by sym, dir from update dir:signum 0^px-prev px by sym from select sym, px, qty from execs where date=2026.10.05, sym in `ABC`XYZ
```
Take the direction per instrument in an inner `update ... by sym`: a `deltas` down a column of
several instruments compares each one's first tick with the previous one's last. The first fill
has no previous price: `0^` puts it in `0` (unchanged), where `signum` of the null would call it
a downtick.

**Runs of consecutive trades at one price**
```q
select px:first px, volume:sum qty, n:count sym by run:sums differ px from execs where date=2026.10.05, sym=`ABC
```
One instrument at a time: across several, each one's first row starts a run against the last.

**Nearest quote (before or after) to a trade:** combine a backward `aj` and a forward `aj` (using negated time) and pick whichever quote timestamp is closer.
```q
select time, px, nearestBid:?[(null bt)|((not null at)&(at-time)<time-bt);abid;bbid], gapMs:1e-6*(0W^time-bt)&0W^at-time from aj[`sym`nt; update nt:neg time from aj[`sym`time; select sym, time, px from execs where date=2026.10.05, sym=`ABC; select sym, time, bt:time, bbid:bpx from bbo where date=2026.10.05, sym=`ABC]; select sym, nt:neg time, at:time, abid:apx from bbo where date=2026.10.05, sym=`ABC]
```
Keep the original quote timestamp under a separate name (`bt`, `at`) on each right side—`aj` overwrites the join key `time` with the left side's time, so `time-time` would always be `0D`.

**Outliers against the group's own mean:** aggregate to the level the question asks about, then
compare each row with the mean and deviation of that aggregate.
```q
select from (select volume:sum `long$qty by date from execs where date within 2026.10.01 2026.10.07, sym=`ABC) where abs[volume-avg volume]>dev volume
```
Over five days the "normal" is five points: say how many it was drawn from. Cast a small integer
to long before summing.

**A percentile within each group, without a lambda:** index the sorted values.
```q
select p90:(asc apx-bpx)[floor 0.9*count apx] by sym from bbo where date=2026.10.05, sym=`ABC
```
Join it back to flag rows above it, and average the flag for a share:
```q
select share:avg wide by sym from (select sym, wide:spread>p90 from (select sym, spread:apx-bpx from bbo where date=2026.10.05, sym=`ABC) lj select p90:(asc spread)[floor 0.9*count spread] by sym from select sym, spread:apx-bpx from bbo where date=2026.10.05, sym=`ABC)
```
Values that move in whole ticks are full of ties, so "above" and "at or above" the cut-off can
differ several-fold: say which you used. Compute it `by` the key, so each instrument is judged
against its own distribution. A time-weighted share (the fraction of the day it was true) weights
each row by its duration: `(sum ?[cond;next[time]-time;0D00:00])%sum next[time]-time`.

**Quantile buckets within each group: `xrank`.** `4 xrank x` puts each value of x in a quartile,
0 to 3; `by` makes the buckets per day (or per side, per instrument).
```q
select n:count spread, avgSpread:avg spread by date, sq from update sq:4 xrank spread by date from select date, spread:apx-bpx from bbo where date within 2026.10.05 2026.10.06, sym=`ABC
```
`rank` is a position, 0 to n-1, not a fraction: `4&floor 4*rank x` puts all but the smallest value
in bucket 4. A matched comparison then keeps the buckets every group has, and weights each bucket
the same for every group.

**Snapshot: the last value before a moment**
```q
select last b1, last bq1, last a1, last aq1 by sym from book where date=2026.10.05, sym=`ABC, time<2026.10.05D15:59
```
One bound, `time<t0`, not a window: a window returns the last row in the window, which differs
when the window is empty. One row comes back however large the table. For several moments,
`aj` a table of moments against the series.

**The average intraday profile across days:** bucket the time of day, accumulate within each day,
then average each bucket across the days.
```q
select profile:avg cum by tod from update cum:sums volume by date from select volume:sum qty by date, tod:30 xbar `minute$time from execs where date within 2026.10.01 2026.10.07, sym=`ABC
```
Bucket the time of day (`` `minute$time ``), not the timestamp, or no two days share a bucket.
A bucket labelled 10:30 completes at 11:00.

**Aggregates over a date range run per partition** when they are `count`, `first`, `last`, `sum`,
`min`, `max`, `avg`, `wavg`, `wsum`, `var`, `dev`, `cov` or `cor`: one partition's memory at a time.
Anything else pulls every partition together, and `med` over a date range signals `'part`. Take
such a statistic per day in an inner select and combine in an outer one:
```q
select rng:avg high-low by sym from select high:max px, low:min px by date, sym from execs where date within 2026.10.01 2026.10.07, sym=`ABC
```

**Walking a 5-level order book for a target quantity Q:** clamp each level's take to the remaining size (`0|rem`), then take the size-weighted average price.
```q
select sym, time, px:(f1*a1)+(f2*a2)+(f3*a3)+(f4*a4)+f5*a5, filled:f1+f2+f3+f4+f5 from update f5:aq5&0|r4 from update r4:r3-f4 from update f4:aq4&0|r3 from update r3:r2-f3 from update f3:aq3&0|r2 from update r2:r1-f2 from update f2:aq2&0|r1 from update r1:5000-f1 from update f1:aq1&5000 from select sym, time, a1, aq1, a2, aq2, a3, aq3, a4, aq4, a5, aq5 from book where date=2026.10.05, sym=`ABC
```
Divide `px` by `filled` for the walk VWAP, and check `filled<Q` for snapshots that cannot fill the full quantity.
The same walk on one snapshot, both sides, for a round trip: `deltas Q&sums` of the level sizes is
each level's take.
```q
select sym, buyPx:(sum (deltas 50000&sums (aq1;aq2;aq3;aq4;aq5))*(a1;a2;a3;a4;a5))%50000&aq1+aq2+aq3+aq4+aq5, sellPx:(sum (deltas 50000&sums (bq1;bq2;bq3;bq4;bq5))*(b1;b2;b3;b4;b5))%50000&bq1+bq2+bq3+bq4+bq5 from select last b1, last b2, last b3, last b4, last b5, last bq1, last bq2, last bq3, last bq4, last bq5, last a1, last a2, last a3, last a4, last a5, last aq1, last aq2, last aq3, last aq4, last aq5 by sym from book where date=2026.10.05, sym=`ABC, time<2026.10.05D15:59
```
`buyPx-sellPx` is the round-trip cost of Q; over the mid, in bps, it compares across names.

**Buckets of equal volume**
```q
select start:first time, end:last time, volume:sum qty by bucket:3&floor 4*(sums qty)%sum qty from execs where date=2026.10.05, sym=`ABC
```
`sums qty` is the running volume; dividing by the day's total and flooring `4*` gives quarters,
and `3&` keeps the final row in the last bucket.

**Correlation of two series on aligned bars**
```q
select r:cor[ra;rm] from select ra:-1+a%prev a, rm:-1+m%prev m from (select a:last px by bar:0D00:01 xbar time from execs where date=2026.10.05, sym=`ABC) ij select m:last px by bar:0D00:01 xbar time from execs where date=2026.10.05, sym=`XYZ
```
`ij` keeps the bars both series traded in. Correlate returns or changes (`1_deltas`), not price
levels, unless levels are asked for.

**One column per instrument: pivot with exec ... by**
```q
exec (`ABC`XYZ)#sym!close by date:date from select close:last px by date, sym from execs where date within 2026.10.05 2026.10.06, sym in `ABC`XYZ
```

**An average over a population, members with none included:** start from the population and
left-join the counts, so a member with no rows counts as 0 rather than disappearing.
```q
select avgn:avg 0^n by dir from (select oid, dir from parents where date=2026.10.05) lj select n:count sym by oid from execs where date=2026.10.05
```

**A difference between two measures is relative, and "which is largest" is a ranking.** A
disparity between two measures of the same thing (TWAP and VWAP, two venues' prices) is a
percentage of one of them unless the question gives units. A question asking which item is
largest wants the ranked table, so the reader sees the runners-up; name the winner in the answer.
```q
`gap xdesc select date, twap, vwap, gap:100*abs 1-twap%vwap from select twap:(next deltas time) wavg px, vwap:qty wavg px by date from execs where date within 2026.10.01 2026.10.07, sym=`ABC
```

**Basis points and percent:** `1e4*x%ref` is bps, `100*x%ref` is percent. Report what the
question asked for; if it did not say, say which you used. Keep q's own type for a duration (a
timespan) unless the question asks for seconds or milliseconds.

**One figure, one column.** When the question asks for a single figure, compute it in q as one
column of one result, not as pieces to combine by hand.

## 7. When a query is refused or fails

| You see | It means | Do this |
|---|---|---|
| `not valid q (assign): fills is a q function...` | A column is named after a q function | Rename the column it names (section 4) |
| `not valid q (dup names for cols/groups x)` | The select lists x, and its `by` returns x too | Drop x from the select list: `select n:count sym by x from t` |
| `not valid q (...)` | q could not parse the query | Check brackets, quotes, and right-to-left order |
| `not found when the query ran: x` | q could not find x while running a query qsp allowed: usually a join key missing from the left table, or a column an inner select did not keep | Keep every key of a keyed join's right side as a column of its left side. Joins chain right to left: in `a lj b lj c`, `c` is joined onto `b` first |
| `unknown or not-permitted column: x` | x is not a column you are granted, or a column computed inside `wj` | Check `describe`; avoid post-processing `wj` |
| `x.y: y is not a part q takes after a dot` | A dotted part q does not have | Use the parts it lists, or cast |
| `full table scan` | A select of a partitioned table does not start with a two-sided bound on the partition column | Put `date=d`, `date in ...` or `date within d0 d1` first, in every nested select too |
| `too many partitions` | The date range reads more partitions than the gateway allows | Narrow the range, or aggregate per day in smaller ranges |
| `nyi` | `exec` or `select[n]` directly on a partitioned table | Wrap a plain select (section 3) |
| `casts to an enumeration` | A cast to a name that is neither a type nor an extraction | Cast to a type (`` `minute$ ``), extract (`` `hh$ ``), or bucket with `xbar` |
| `function not permitted: \: (each-left...)` | A lambda, a local assignment, an iterator applied by its glyph (`+\:` in a `wj` window), or a function off the list | Use a built-in; build `wj` windows as two lists, or use the cumulative-sum technique |
| `x is a column this query names, but that nm is taken on this server` | A nested select's computed column shares a name with something on the server | Rename that column in both places |
| `a where after a value: ...` | An outer `where` written after an unparenthesised nested select | Put the nested select in parentheses (section 3) |
| `expression head is not a function: ...` | A list placed before its argument, which q reads as indexing | Index with `@` or brackets, or restructure |
| `aj: the right dir has no column time to join on` | A key of a keyed join is missing from one side, often renamed | Keep the key columns, under their names, on both sides |
| `lj requires a keyed right-hand table` | `lj`/`ij`/`pj` right side is an unkeyed select | Group the right select with `by <keycol>`, e.g. `select first col by keycol from ...`, or use `ej` |
| `result exceeds the maximum permitted row count` / `qty` | The result is larger than the gateway returns | Aggregate, or take the first rows with `select[n]` over a select |
| `type` | Mixed types: a symbol where a number is expected, a timestamp compared with a date | Check the column types in `describe`; cast |
| `length` | Two lists of different lengths combined | Usually a where clause comparing a column with a list: use `in` |
| `stop: the query ran longer than the timeout` / `wsfull: ...memory` | The query read or joined too much | Narrow the dates and instruments, filter both sides of a join first, aggregate before joining |

**Wrong without an error:** nulls from an as-of join with no earlier row; a minute-part time
comparison (section 5); `differ` or `deltas` across series that should be separate (e.g. across
venues `venue` before pooling); `bin` with rows after the last edge; `deltas` keeping the first
value; correlating raw price levels instead of returns (`-1+p%prev p` or `1_deltas p`); reporting
`min pnl` instead of peak-to-trough drawdown (`min pnl-maxs pnl`); a count of rows where a count
of distinct keys was meant; or a suspicious `0.0`, `0n`, or `1973` timestamp. Section 1's
independent check is how you catch these.

## 8. Reading results

A client may show only part of a large result. Aggregate to the grain the question asks for, or
take a few rows with `select[n]` over a select to inspect, and use `count` to know the full size.
Never answer from a truncated listing as if it were complete.

## 9. Sizing a query

A query's size is its rows times the bytes of the columns it returns. `describe` gives each
column's bytes per row - a date is 4, a float 8, a symbol whatever its text is - and the limits:
`maxrows` and `maxsize` refuse a result that is too big, after the work is done, and the timeout
(`timeout_s`) and memory cap stop a query that does too much work. `estimate` does the arithmetic
before anything runs: for each table the query reads, the rows its where clause selects (counted
as you, with your row filter) and their bytes; the result's rows and bytes; and a verdict -
`fits`, `large` or `toobig` - with what to change. A grouped result's rows are a bound, the rows
it reads.

- **The work is in the reads, not the result.** An aggregate over a week returns a few rows and
  reads millions. A join is as big as both its sides: filter each side to what the other needs
  (the same instruments, the same window) before joining, and aggregate before a join rather than
  after.
- **A result over `maxrows`** cannot be returned at all: aggregate to the grain the question asks
  for, or take a few rows with `select[n]` over a select.
