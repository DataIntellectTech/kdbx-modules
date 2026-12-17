# di.torq.proc.reporter

The reporter process type: runs the reports listed in a csv on a schedule, against a process or through
the gateway, and passes each result to a handler that can email it, write it to a file or publish it.
Query status and a log of every step are kept in root tables for IPC clients.

Ported from `TorQ/code/processes/reporter.q`. TorQ's ready-made checks (`code/common/monitoringchecks.q`)
are ported as `di.torq.checks`, which `di.torq` publishes as `.checks.*` on every process, so a report
query such as `.checks.memorycheck[2000000000]` runs on the process it targets.

## Dependencies

- Injected: `log`, `timer`, `servers`. `init` errors if any is missing, and is idempotent. The reporter
  sets no `.z.*` handler, so it needs no `handlers`.
- `use`d: `di.util.cfg`, `di.asyncutil` (async postback), `di.email` (the email handlers), `di.os`
  (deleting temporary report files).
- Root: `.servers.SERVERS` to find a target, `.ps.publish` for `publishresult`, and `.gw.asyncexecjpt` on
  the gateway for gateway reports.

## Config

Defaults are in `di/torq/settings/reporter.q`.

| key | default | meaning |
|---|---|---|
| `inputcsv` | `"appconfig/reporter.csv"` | the report csv, under `TORQXAPPHOME` |
| `writetostdout` | `1b` | log each `querylogs` message through the logger as well |
| `flushqueryloginterval` | `1D00:00:00` | `querylogs` rows, and `querystatus` rows for finished runs, older than this are flushed every two minutes |
| `connections` | `` `gateway`rdb`hdb `` | processes to connect to |
| `email` | `` (enlist`enabled)!enlist 0b `` | passed to `di.email`'s `init`; email is off until enabled - see `di/email/email.md` |

## The report csv

Pipe-delimited, one report per row:

```
name|query|resulthandler|gateway|joinfunction|proctype|procname|start|end|period|timeoutinterval|daysofweek
memory|.checks.memorycheck[2000000000]|emailalert[0D00:30;"ops@example.com"]||raze|rdb|rdb1|09:00|17:00|00:05|0D00:00:10|1 2 3 4 5
counts|select count i by sym from trade|writetofiletype["/tmp/";"counts";"csv"]|gateway|raze|rdb hdb||18:00|18:00|00:00|0D00:01|1 2 3 4 5
```

- `query`: a string evaluated on the target, or on each process the gateway queries.
- `resulthandler`: a string that evaluates to a function of the result dictionary
  (`` `queryid`time`name`procname`proctype`result ``), usually a built-in handler with all but its
  last argument given.
- `gateway`: empty to query a process directly; otherwise the gateway's proctype, with `proctype`
  listing the types it queries (space-separated) and `joinfunction` joining their results.
- `proctype` / `procname`: without a gateway, the target's type and, optionally, its name. With a
  gateway, `procname` optionally names the gateway.
- `start`, `end`, `period`: minutes; the report runs every `period` from `start` to `end`. `start`
  equal to `end` runs it once.
- `timeoutinterval`: a query still running after this is marked timed out; `0W` for never. Write `0W`,
  not `0Wn`: the csv parser reads `0Wn` as null, and a null rejects the whole file.
- `daysofweek`: the days it runs, as `date mod 7`, so 0 is Saturday and 1 Sunday.

A missing or invalid csv is logged and the process exits with code 1 (TorQ exited 0, which hid the failure from
scripts and supervisors).

## Result handlers

Named in the csv and published at root under TorQ's names:

| handler | description |
|---|---|
| `emailalert[period;recipients;data]` | email `data[`result]`messages`, at most once per `period` per process and report; nothing is sent for an empty result, and a failed send is retried on the next run |
| `emailreport[temppath;recipients;filename;filetype;data]` | write the result to a file, email it as an attachment, delete the file |
| `writetofiletype[path;filename;filetype;data]` | write the result to `path,filename_procname_<datetime>.filetype`; `filetype` is a key of `.h.tx`, e.g. `"csv"` |
| `writetosplayed[path;file;data]` | append the result to a splayed table under `path` |
| `publishresult[data]` | publish the result as a `reporterprocessresults` row |

`recipients` is a string, comma-separated for several. A root `writecustom[qid;msg;err]`, if defined, is
called for every `querylogs` message, as in TorQ.

## Root names

Published under TorQ's names so TorQ clients and csvs work unchanged: the handlers above, `postback` and
`gwpostback` (the postback targets), `runreportnow`, and the tables `reports`, `querystatus`, `querylogs`,
`reporterprocessresults` and `emailstats`. `di/torq/permissions/default.q` grants `postback` and
`gwpostback` to `systemuser`, since results arrive on the reporter's own handles.

`querystatus` `stage` is `R` running, `C` complete, `E` error or `T` timed out.

## Exports

| function | description |
|---|---|
| `init[config;deps]` | set up tables, email and timers, load the csv, schedule today's reports, connect |
| `version` | module version |

Everything else is reached by its root name, over IPC or from the csv.

## Differences from TorQ

Needed for TorqX, or fixes to code that could not have worked:

- `procname` and `proctype` in each result are filled in by the reporter from `.servers.SERVERS`, since
  TorqX sets no `.proc.procname`; TorQ's would read `` `nontorq ``.
- The message for a failed send to the gateway is built correctly; TorQ's signalled a type error instead.
- A query that fails on the target is logged with the target's procname
  (`Query execution failed on remote process rdb1: type`); TorQ named its proctype, which does not say
  which process when several share a type.
- `emailalert` records an alert as sent only once the send succeeds. TorQ recorded it before sending,
  so a failed send (say the mail server was briefly down) held back the alert for the whole `period`.
- A reporter started after a report's last slot before `end` does not schedule it today. Otherwise
  the timer ran it once at `end`, the only case where a run landed on `end`.
- Finished runs are flushed from `querystatus` with `querylogs`, after `flushqueryloginterval`. TorQ
  never cleared it, so it grew by a row per run until a restart, and the scans `send` and
  `checktimeout` make of it slowed with it. A run still going is never removed. The log file keeps
  every step of every run when `writetostdout` is on, the default.
- When several runs time out at once, each is marked `T` unless it already errored. TorQ decided for
  the whole batch from the first run's stage, so one errored run left the others showing `R` for good.
- A run whose handler logged a failure without signalling, such as a failed email, ends with
  "Finished report with errors"; TorQ logged "Finished report" though the run was `E`.
- Email goes through `di.email`. When email is disabled the log says so, where TorQ logged a failed send.
  Each message is wrapped in a `<div>`, because `di.email` escapes text that does not start with `<`
  and the checks build html.
- Timer jobs go through the injected timer: TorQ's scheduling mode 2 (next run after the previous run
  ends) is `di.timer`'s mode 3, and the midnight `datecheck` uses mode 1 so it stays on midnight.
- `di.torq.checks` returns one row per message; TorQ's returned one row per character, as it built each
  message with `,:` on an empty list. `hdbdatecheck` names the right tables when some are not loaded.
  The time in a check message is always labelled GMT.

- A report first runs at the next slot in its window. TorQ passed the timer one period before that
  slot, so a report scheduled before its window opened ran one period early: a 09:00 to 10:00 report
  every 15 minutes first ran at 08:45. See [When a report runs](#when-a-report-runs).

Kept as in TorQ, though questionable (a candidate for a later fix, see below):

- A `period` of zero with `start` before `end` runs on every timer cycle until `end`.

## When a report runs

`datecheck` schedules each report due today at start-up and at midnight. Its slots are `start`,
`start+period`, ... up to `end`. The first run is the next slot from now: `start` when the reporter starts
before the window, or the next slot when it starts inside it. After that, each run is scheduled one
`period` after the previous run *finished* (TorQ's mode 2, `di.timer` mode 3), and the job stops once the
next run would be after `end`.

For `start` 09:00, `end` 10:00, `period` 15 minutes:

| Reporter started | Runs |
|---|---|
| 08:20 | 09:00, 09:15, 09:30, 09:45 |
| 09:20 | 09:30, 09:45 |
| 09:50 | none today |

There is no run at 10:00, as in TorQ: each run lands a little after its slot, so the run due at `end`
falls just after it. A reporter started after the last slot before `end` (09:45 here) therefore has
nothing left to run, and does not schedule the report until tomorrow; it logs "no run left in today's
window". To include a run at a time, set `end` a little after it (10:01 here). Rescheduling
from the end of each run means a slow run delays the next rather than stacking up, and the slots drift
later by the run time. A report with `start` equal to `end` runs once at `start`.

## Improvements on TorQ

Added because each removes a common cause of confusion or noise, is small, and changes nothing for a
working TorQ csv:

1. **Precise csv errors.** TorQ rejected a bad csv with one message for the whole file ("null values were
   found in the csv file"), stopped at the first kind of problem, and found a misspelt handler or an
   unparseable query only when the report first ran, possibly hours later. Now:
   - every problem is listed at once, by csv line, e.g.
     `File not loaded: line 2: null value in query; line 3: joinfunction cannot be null if gateway is not null`;
   - a missing column is named (TorQ failed with the column's name as a bare error);
   - `query` and `resulthandler` must parse, and an unreadable `daysofweek` is reported as a null value;
   - a `resulthandler` naming a function that is not defined is logged as an error. Under `di.torq` this
     runs once the app code, which may define handlers, has loaded. It is logged rather than fatal, since
     the function may still be defined before the report runs.
2. **Run a report now.** `runreportnow[name]` sends a report straight away, whatever its window or day,
   and returns its query id. In TorQ the only way to try a new report was to edit its window and wait.
3. **No overlapping runs.** A report still running from its previous slot is not sent again; the skip is
   logged and `runreportnow` returns null. TorQ sent another copy every period, so a slow gateway or
   process built up a backlog. A run counts as running until its result arrives, it errors or it times
   out, so give a report a `timeoutinterval`: with `0W`, a result that never arrives (say the target
   restarted mid-query) stops that report until the reporter restarts.
4. **Late results are ignored.** A result arriving after its query timed out is logged and dropped. TorQ
   still ran the handler, so a late alert was emailed anyway, and the stage changed from `T` to `C`,
   hiding the timeout.
5. **One bad report does not stop the rest.** `datecheck` schedules each report on its own, so a report
   that fails to schedule is logged (`Failed to schedule report <name>: <error>`) and the reports after
   it are still scheduled. TorQ trapped the whole list, so one failure dropped every report after it.
6. **Results are checked for missing keys.** A result posted back must have every key in
   `queryid time name procname proctype result`; the missing ones are named in the error. Extra keys
   are allowed and passed to the handler. TorQ only rejected a result missing every key.

## Testing

`test.csv` (135 tests, run with `k4unit`'s `moduletest`, one suite per q process) spawns a real target
and a fake gateway, so postbacks go over real IPC; the timer, servers and log are mocks that record
their calls. A spawned process checks that a bad csv exits with code 1, with a control process that exits 0.

The suite was trimmed from 127 tests so each one can fail on its own, then grew to 128 with tests for
the review fixes (a failed email send, several runs timing out at once, flushing finished runs, and no slot left in the window, tested with fixed times so the
result does not depend on when the suite runs), then to 135 with tests from the second review (a report
that fails to schedule does not stop the rest, a result missing keys is rejected, a result with an
extra key is accepted, and the bad-csv exit code):

- Dropped tests that later tests already cover: the root tables and functions (every later test uses
  them by their root names), the "empty query" and "gateway without join function" csv errors (the
  "every problem at once" test checks both messages), a control load of the fixture rows (`init` loads
  the same file), and the missing-csv exit (the loader test shows a missing file signals; the bad-csv
  exit test shows a signal exits).
- Dropped a test that only checked the "Reporter Process Initialised" log line.
- Merged tests of one value's fields into one comparison: shipped defaults, the housekeeping jobs, a
  repeating report's timer job, a run-once report's timer job.
- The four "init without a dependency" tests checked only that init failed, which any error would
  pass; they now check the error names the missing dependency (`initerr` in `test.q`).

Kept on purpose: the `nextperiod` unit tests (the only check on the scheduling slots), the control
process for the exit tests (without it "a bad csv exits" passes if every process dies), and the log
tests for messages users rely on (the skip, the timeout, the late result, "Finished report with
errors"). Five deliberate breaks to the code (scheduling mode, timeout interval, a dependency message,
run-once count, the procname in remote errors) each failed a test.

## Future work

Possible improvements, not built:

- Treat a zero period as run-once.
- Run on the fixed grid (`di.timer` mode 1), so slots do not drift and the run at `end` happens; a run
  still going at its next slot is already skipped (improvement 3).
- `cancelrun[qid]`: mark a running run cancelled, so its late result is ignored and the report's next
  slot is not skipped. Today a run cannot be stopped, and one with a `0W` timeout whose result never
  arrives blocks the report until a restart. The query on the target would still run to the end; the
  reporter cannot interrupt another process.
- An optional timeout on `runreportnow`, e.g. `runreportnow[name;0D00:05]`; today it uses the csv's
  `timeoutinterval`.
- `reloadreports[]`: reload the csv without a restart; today a changed report needs one.
- Enable or disable a report at runtime, as the monitor's `enablecheck` / `disablecheck`, to mute a noisy
  alert without editing the csv.
- `reportstatus[]`: one row per report with its last run, last stage, duration and next run;
  `querystatus` has one row per run.
- A `timezone` setting, through `di.tz`, so windows are written in local time; today they are GMT, so a
  09:00 report runs at 10:00 local during UK summer time.
- Notify when a report errors or times out; today a failing report is visible only in the log and
  `querylogs`.
- An "all clear" email when an alert's condition clears; `emailalert` only repeats while it holds.
- Retry later in the window when the target is not connected; today that slot fails.
- Accept `mon tue ...` in `daysofweek`; `0` meaning Saturday is easy to get wrong.
- Attach reports with `di.email`'s `senddata`, which sends a q object directly, so `emailreport` needs no
  temporary file.
- Record why an email failed in `querylogs`. Today the line says only "failed to send email"; the
  reason (e.g. `curl: (64) STARTTLS not supported`) is in the process log, because `di.email`'s
  `history` keeps the status but not the error. Needs an error column in `di.email`'s history.
- In `di.permissions`: a call to a name that does not exist fails with
  `pm: no read permission on [name]`, as in TorQ, which reads as a permissions problem when it is a
  typo. Something like "is not defined, or you have no read permission on it" would be clearer without
  telling a user which names exist.
- Less likely: report definitions in TOML, several handlers per report (a lambda can already call
  two), keeping `querystatus` across restarts, holiday calendars, Parquet output.

## Example

```q
/ on the reporter, over IPC
runreportnow`memory
select from querystatus where name=`memory
select from querylogs where queryid=last querystatus`queryid
```
