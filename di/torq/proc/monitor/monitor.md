# di.torq.proc.monitor

The monitor process type: runs scheduled checks against other processes and keeps their results in
root tables for IPC clients. Heartbeats are left to `di.torq.heartbeat`, which the monitor's settings
switch to subscribe to every process. Segmented tickerplants send none, as expected: like TorQ's, they
leave `heartbeat` out of their pub/sub tables. The latest heartbeat of each process is in
`.m.di.0torq.0heartbeat.hb` (TorQ's `.hb.hb`).

Ported from `TorQ/code/processes/monitor.q` and `TorQ/code/monitor/checkmonitor.q`. Not ported: the
web UI and the Datadog result checker. `.checks.*` from `monitoringchecks.q` is not ported: nothing
in TorQ uses it, and its HTML message output suits the reporter more than the monitor.

## Dependencies

- Injected: `log`, `timer`, `handlers`, `servers`. `init` errors if any is missing, and is idempotent.
- `use`d: `di.util.cfg`, `di.asyncutil`.

## Config

Defaults are in `di/torq/settings/monitor.q`.

| key | default | meaning |
|---|---|---|
| `configcsv` | `"appconfig/monitorconfig.csv"` | the check csv, under `TORQXAPPHOME` |
| `configstored` | `""` | `checkconfig` saved on exit and read instead of the csv, under `TORQXDATAHOME`; empty for none, so checks added over IPC are lost on restart |
| `runcheckinterval` | `0D00:00:05` | how often due checks are sent |
| `checkinginterval` | `0D00:00:07` | how often overdue checks are failed |
| `lagtime` | `0D00:01:00` | how long past `nextrun` a running check is failed |
| `cleartrackinterval` | `0D01:00:00` | how often old `checktracker` rows are cleared |
| `agecheck` | `0D12:00:00` | age of a `checktracker` row that gets cleared |
| `connections` | `` `ALL `` | processes to connect to |
| `logmsgsubscriber` | `0b` | subscribe to `logmsg`; off until processes publish log messages |

## The check csv

```
family|metric|process|query|resultchecker|params|period|runtime
datacount|tradecount|rdb1;rdb2|{[p] count trade}|checkcount|`varname`count`cond!(`trade;10;`morethan)|0D00:01|0D00:00:01
```

- `process`: one or more procnames, `;`-separated, giving one check each.
- `query`: evaluated on the target with `params`.
- `resultchecker`: a root function name, called as `f[params;resultrow]` and returning
  `` `status`result!(status;message) ``. Built in: `checkcount`, `queuecheck`, `truefalse`, `resulttrue`.

## Root names

Published under TorQ's names so TorQ clients work unchanged: the exports below, `checkresulthandler`
(the postback target), the result checkers, and the tables `checkconfig`, `checkstatus`, `checktracker`
and `logmsg`. `di/torq/permissions/default.q` grants `checkresulthandler` to `systemuser`, since
postbacks arrive with a null user.

## Exports

| function | description |
|---|---|
| `init[config;deps]` | set up tables, handlers and timers, load the checks, connect |
| `addcheck[dict]` | add a check from a dict of the csv columns, type-checked |
| `copyconfig[checkid;procname]` | copy a check to another process |
| `enablecheck[checkid]` / `disablecheck[checkid]` | turn a check on or off |
| `updateconfig[checkid;key;value]` | set one `params` value; key and type must match |
| `forceconfig[checkid;dict]` | replace `params`, unchecked |
| `updateconfigfammet[family;metric;key;value]` | `updateconfig` by family and metric |
| `currentstatus[checkids]` | status of those checks, or all if null |
| `statusbyfam[families]` | `checkstatus` for those families, or all if null, failures first |
| `timecheck[timespan]` | median network and queue time, and whether it is under `timespan` |
| `version` | module version |

## Differences from TorQ

- A check on an unconnected process fails at once with `"no handle connection"` and is retried after
  `lagtime`. TorQ recorded the same status but still sent to the null handle, leaving the check
  "running" and an unanswered `checktracker` row until the `lagtime` timeout.
- Checks use live handles only, so a restarted process is checked again once `di.torq.servers`
  reconnects it (its `retry`). TorQ re-dialled a dead process on every check run, which could block.
- A result for a run no longer in `checktracker` (older than `agecheck`) is logged and ignored; TorQ
  added a null row to `checkstatus`.
- `copyconfig` copies the check it is given; TorQ always copied the last one.
- A missing check csv is logged and the monitor starts with no checks.
- `logmsg` subscription is off by default; TorQ always subscribed.

## Future work

- With `connections:`ALL`, the monitor retries every process discovery lists, as TorQ did: processes
  that are not running and rows with port 0 (one-shot processes such as a loader), which can never be
  dialled. Each attempt logs a warning, so a short `retry` makes the log noisy. Skipping port 0 in
  `di.torq.servers`' `register` would remove most of it.
- As in TorQ, `addcheck` and `copyconfig` accept a check whose family, metric and process already
  exist, so the same query runs twice and `updateconfigfammet` updates only the first. `addcheck`
  could refuse it.

## Example

```q
addcheck `family`metric`process`query`resultchecker`params`period`runtime!(
  `rdb;`tradecount;`rdb1;"{[p] count trade}";"checkcount";`varname`count`cond!(`trade;0;`morethan);0D00:01;0D00:00:01)
currentstatus 0Ni
updateconfig[1i;`count;5]
select procname,time,warning,error from .m.di.0torq.0heartbeat.hb
```
