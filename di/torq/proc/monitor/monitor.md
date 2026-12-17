# di.torq.proc.monitor

The monitor process type: runs scheduled checks against other processes and keeps their results in
root tables for IPC clients. Heartbeats are left to `di.torq.heartbeat`, which the monitor's settings
switch to subscribe to every process, bar the tickerplant types in `heartbeatexcludetypes`, which
send none. The latest heartbeat of each process is in
`.m.di.0torq.0heartbeat.hb` (TorQ's `.hb.hb`). It also collects every process's warning and error log
lines (`logmsg`) and serves TorQ's web page showing both.

Ported from `TorQ/code/processes/monitor.q`, `TorQ/code/monitor/checkmonitor.q` and TorQ's `html/`.
Not ported: the Datadog result checker. `.checks.*` from `monitoringchecks.q` is not ported: nothing
in TorQ uses it, and its HTML message output suits the reporter more than the monitor.

## Dependencies

- Injected: `log`, `timer`, `handlers`, `servers`. `init` errors if any is missing, and is idempotent.
- `use`d: `di.util.cfg`, `di.asyncutil`, `di.html` (the web page) and `di.torq.heartbeat` (its `gethb`
  and `sethooks`).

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
| `logmsgsubscriber` | `1b` | subscribe to every process's `logmsg` |
| `logmsgexcludetypes` | `` `tickerplant`chainedtp`segmentedtp`segmentedchainedtp `` | proctypes not subscribed to for `logmsg`: they publish none |
| `htmldir` | `""` | the web page's directory, under `TORQXAPPHOME`; empty for `html/` in this module |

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
(the postback target), the result checkers, the tables `checkconfig`, `checkstatus`, `checktracker`
and `logmsg`, and `monitorui` (the web page). `di/torq/permissions/default.q` grants `checkresulthandler` to `systemuser`, since
postbacks arrive with a null user.

## Web page

TorQ's page, copied into `html/`: a heartbeat table, the last 20 log messages and a chart of errors per
bucket of minutes. Open it at

```
http://<monitorhost>:<monitorport>/.non?monitorui[]
```

- `monitorui[]` reads `html/index.html` and fills in the monitor's port, so the page opens a websocket
  back to the monitor, on the host the page was loaded from. Its css, js and images are served from the same directory, which is
  `.h.HOME`.
- On connecting, the page calls `start`, which subscribes it to `heartbeat`, `logmsg` and `lmchart` and
  returns all three. After that, heartbeats are pushed as they arrive, a process's row again when
  `di.torq.heartbeat` flags it in warning or error, and each log message with the updated chart.
  Changing the chart's bucket calls `bucketlmchart`.
- Those two are the only functions the page can call (`di.html` refuses any other name).
- Under di.torq the page is set up through `.proc.addinitlist`, after heartbeats and permissions are
  wired. Its heartbeat hooks replace any `processwarning` or `processerror` in config.
- With `di.permissions` enabled the page is off: it refuses websockets, as TorQ's permissions did, so
  `di.html` logs a warning and the monitor runs without it.

## Exports

| function | description |
|---|---|
| `init[config;deps]` | set up tables, handlers and timers, load the checks, connect |
| `addcheck[dict]` | add a check from a dict of the csv columns, type-checked; refuses one already on the same family, metric and process |
| `copyconfig[checkid;procname]` | copy a check to another process, unless it is already there |
| `enablecheck[checkid]` / `disablecheck[checkid]` | turn a check on or off |
| `updateconfig[checkid;key;value]` | set one `params` value; key and type must match |
| `forceconfig[checkid;dict]` | replace `params`, unchecked |
| `updateconfigfammet[family;metric;key;value]` | `updateconfig` by family and metric |
| `currentstatus[checkids]` | status of those checks, or all if null |
| `statusbyfam[families]` | `checkstatus` for those families, or all if null, failures first |
| `timecheck[timespan]` | median network and queue time of the checks that have returned, and whether it is under `timespan`; null and `0b` if none has |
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
- `logmsg` is not subscribed to on the tickerplant types (`logmsgexcludetypes`), which publish none.
  TorQ subscribed to every process.
- The page can call only `start` and `bucketlmchart`. TorQ's `.html.evaluate` ran any function a
  browser named.
- `monitorui[]` reads the page on each request, so an edit shows on reload. TorQ read it once at
  start-up.
- The page's one change: its websocket goes to the host the page was loaded from
  (`window.location.hostname`). TorQ filled in the monitor's host name as the server saw it, which a
  browser may not resolve (on WSL, `<host>.localdomain` is unknown to Windows).

TorQ bugs fixed, each covered by a test that fails without the fix:

- A csv missing columns is logged and leaves no checks. TorQ signalled, which stopped start-up.
- csv errors name the csv line (header is line 1). TorQ gave the 0-based data row, so "row 1" was line 3.
- `addcheck` and `copyconfig` refuse a check whose family, metric and process already exist, naming
  its checkid. TorQ added it, so the same query ran twice and `updateconfigfammet` updated only the
  first. A csv that lists the same check twice still loads both.
- A check failed for running past `lagtime` has result `"no result within lagtime"` and is retried
  after another `lagtime`. TorQ left the previous run's result, often `""`, beside the failed status,
  and left `nextrun` in the past, so the check was resent on the next tick and failed again on the
  tick after: a process that never answered got a new query every 7-10s, each queued behind the last.
- `timecheck` takes the median over checks that have returned. TorQ included checks with no result,
  and `med` sorts nulls first, so the median was too low (1s for runs of 1s, 3s and 5s with two
  unanswered) or null, and `loadstatus` was then `1b` whatever the limit.
- The `truefalse` and `resulttrue` messages have a space after the variable name ("variable vis
  returning false" in TorQ).

## Future work

- With `connections:`ALL`, the monitor retries every process discovery lists, as TorQ did: processes
  that are not running and rows with port 0 (one-shot processes such as a loader), which can never be
  dialled. Each attempt logs a warning, so a short `retry` makes the log noisy. Skipping port 0 in
  `di.torq.servers`' `register` would remove most of it.
- Checks added or changed over IPC are kept only through `configstored`, a binary file written on
  exit: with the default `""` they are lost on restart, a crash loses them either way, and once the
  file exists later edits to the csv are ignored. Saving on each change, and a `savecsv` that writes
  `checkconfig` back in the csv's format, would fix this.
- Publish check results over `di.pubsub` (as an unkeyed table, on each result or only when `status`
  changes), so dashboards and alerting can subscribe rather than poll. TorQ only pushed heartbeats
  and log messages to its web page, as this one does. Best designed alongside the Datadog checker.

## Example

```q
addcheck `family`metric`process`query`resultchecker`params`period`runtime!(
  `rdb;`tradecount;`rdb1;"{[p] count trade}";"checkcount";`varname`count`cond!(`trade;0;`morethan);0D00:01;0D00:00:01)
currentstatus 0Ni
updateconfig[1i;`count;5]
select procname,time,warning,error from .m.di.0torq.0heartbeat.hb
```
