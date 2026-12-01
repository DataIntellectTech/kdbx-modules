# di.torq.proc.monitor

The monitor process type. It does two things:

- runs **configurable checks** against other processes on a schedule. Each check is a query sent
  asynchronously to a named process, and a result checker that judges what comes back. Results
  land in root tables that clients query over IPC.
- **collects log messages** (`logmsg`) published by every process it connects to, when
  `logmsgsubscriber` is on.

Heartbeats are not handled here. The monitor's settings turn on `di.torq.heartbeat`'s subscriber,
which subscribes to every process's heartbeats and flags warnings and errors.

Ported from `TorQ/code/processes/monitor.q` and `TorQ/code/monitor/checkmonitor.q`. The web UI
(`html/index.html`, `.html.*`, `lmchart`) is not ported yet, and neither is the Datadog result
checker (`TorQ/code/monitor/datadogchecks.q`).

`.checks.*` from `monitoringchecks.q` is not ported: nothing in TorQ uses it, and its HTML message
output suits the reporter more than the monitor.

## Dependencies

- **Injected** (from di.torq): `log`, `timer`, `handlers`, `servers`.
- **`use`-imported**: `di.util.cfg` (declared in `deps.toml`) and `di.asyncutil` (for `postback`).

## Loading

`di.torq` starts it for proctype `monitor`. To start it directly:

```q
mon:use`di.torq.proc.monitor
logging:use`di.util.log
mon.init[config;`log`timer`handlers`servers!(logging.logdict`log;timerdep;handlersdep;serversdep)]
```

`init` errors if any dependency is missing. It is idempotent: a second call sets no new timer jobs
or handlers and does not reload the checks.

## Config

Declared in `di/torq/settings/monitor.q`; each also has the same code-side default.

| key | default | meaning |
|---|---|---|
| `configcsv` | `"appconfig/monitorconfig.csv"` | the check csv; relative paths resolve under `TORQXAPPHOME` |
| `configstored` | `""` | the stored `checkconfig`, read instead of the csv if present and written on exit; empty for none; relative paths resolve under `TORQXDATAHOME` |
| `runcheckinterval` | `0D00:00:05` | how often due checks are sent |
| `checkinginterval` | `0D00:00:07` | how often checks running too long are failed |
| `cleartrackinterval` | `0D01:00:00` | how often old `checktracker` rows are cleared |
| `agecheck` | `0D12:00:00` | age at which `checktracker` rows are cleared |
| `lagtime` | `0D00:01:00` | a check still running this long after its `nextrun` is failed |
| `connections` | `` `ALL `` | the processes to connect to |
| `logmsgsubscriber` | `0b` | subscribe to every connected process's `logmsg`; off until processes publish log messages |

The settings file also sets `heartbeatsubscribeenabled:1b` and `heartbeatsubscribetypes:`ALL`,
which `di.torq.heartbeat` reads.

## The check csv

Pipe-delimited, one check per row, in TorQ's format:

```
family|metric|process|query|resultchecker|params|period|runtime
datacount|tradecount|rdb1;rdb2|{[p] count trade}|checkcount|`varname`count`cond!(`trade;10;`morethan)|0D00:01|0D00:00:01
```

- `process`: a procname, or several separated by `;`, giving one check per process.
- `query`: q text evaluated on the target with `params` as its argument.
- `resultchecker`: the **name** of a function, resolved at root, called as `f[params;resultrow]`.
  It returns `` `status`result!(status;message) ``. The built-in result checkers are `checkcount`, `queuecheck`, `truefalse`
  and `resulttrue`. An app adds its own by defining a root function and naming it.
- `params`: a q dictionary, passed to both the query and the result checker.
- `period`: how often to run the check. `runtime`: how long it should take.

Rows whose `params` do not parse, or are not a dictionary, are logged as errors.

## Root tables and functions

As in TorQ, these are published at root under the same bare names, so TorQ clients work unchanged:

- **Tables:**
  - `checkconfig`: the checks
  - `checkstatus`: the last result of each check
  - `checktracker`: requests sent and their raw results
  - `logmsg`: log messages received
- **Functions:**
  - the API below
  - `checkresulthandler`: the postback target the checked processes call
  - the four result checkers

With permissions enabled, the checked processes' postbacks arrive with a null user, so
`di/torq/permissions/default.q` grants `checkresulthandler` to `systemuser`.

A root `upd` wrapper stores `logmsg` rows and passes every update on to the `upd` it wrapped.
`di.torq.heartbeat` wraps it in turn to store heartbeats.

## Exports

| function | description |
|---|---|
| `init[config;deps]` | validates deps, reads config, creates the root tables, publishes the API, registers handlers and timer jobs, loads the checks, connects, and subscribes to `logmsg` if `logmsgsubscriber` is on |
| `addcheck[dict]` | add a check; keys `` `family`metric`process`query`resultchecker`params`period`runtime ``, type-checked |
| `copyconfig[checkid;procname]` | add a copy of a check that runs on another process |
| `enablecheck[checkid]` / `disablecheck[checkid]` | set whether a check runs |
| `updateconfig[checkid;key;value]` | set one `params` value; the key must exist and the type must match |
| `forceconfig[checkid;dict]` | replace a check's whole `params`, unchecked |
| `updateconfigfammet[family;metric;key;value]` | `updateconfig` for the first check with that family and metric |
| `currentstatus[checkids]` | status columns for those checks, or all if null |
| `statusbyfam[families]` | `checkstatus` for those families, or all if null, ordered by status then timerstatus |
| `timecheck[timespan]` | the median network and queue time of the checks, and whether it is under the timespan |
| `version` | the module version |

## How a check runs

1. **Sending:** every `runcheckinterval`, `runnow` sends each active check whose `nextrun` has
   passed and is not already running. `runcheck` sends it with `di.asyncutil`'s `postback`,
   records the request in `checktracker`, and marks the check running.
2. **Judging:** the target evaluates the query and posts the result back to `checkresulthandler`.
   If the query succeeded, the check's result checker judges it. `checkstatus` gets the status,
   the timings and the message, and `nextrun` becomes now plus `period`. `timerstatus` is 1 if the
   query ran within `runtime`.
3. **Timeouts:** every `checkinginterval`, a check still running more than `lagtime` past its
   `nextrun` is failed.
4. **Clean-up:** every `cleartrackinterval`, `checktracker` rows older than `agecheck` are deleted.

## Differences from TorQ

- **A check whose process is not connected is not sent.** It is recorded straight away with
  status 0 and result `"no handle connection"`, and retried after `lagtime`.
  - TorQ recorded the same status but then went on: it sent to the null handle (the error was
    trapped), added a `checktracker` row that never got a reply, and marked the check running.
    The check then sat "running" until the `lagtime` timeout reset it, about a minute later.
  - The status and the retry timing seen by clients are unchanged. The check is no longer shown
    as running, and no `checktracker` row is added for a request that was never sent.
  - The retry delay was a useful side effect in TorQ, whose handle lookup tried to reopen dead
    connections, which could block. Here the servers dependency returns live handles only, and
    reconnecting is left to `di.torq.servers`.
- **`copyconfig` copies the check it is given.** TorQ's `where checkid=checkid` compared the
  column with itself, so it always copied the last check.
- **A missing check csv is logged, and the monitor starts with no checks.** TorQ shipped a
  header-only csv, so it always had a file.
- **Handles are looked up from the live server rows.** There is no attempt to reopen a dead
  connection.
- **`logmsg` subscription is off by default (`logmsgsubscriber:0b`).** Nothing in kdbx-modules
  publishes `logmsg` yet (TorQ's `.lg.publish` is not ported). Subscribing would only make each
  process reject the unknown table, so it stays off until log publishing exists. TorQ always
  subscribed.

## Example

```q
/ on a running monitor
addcheck `family`metric`process`query`resultchecker`params`period`runtime!(
  `rdb;`tradecount;`rdb1;"{[p] count trade}";"checkcount";`varname`count`cond!(`trade;0;`morethan);0D00:01;0D00:00:01)
currentstatus 0Ni
updateconfigfammet[`rdb;`tradecount;`count;100]
```
