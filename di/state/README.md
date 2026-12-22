# di.state

A KDB-X module that snapshots and tracks the state of a q process over time — namespaces,
variables, views, system settings, and optional environment variables and IPC handles — with
capture-time filtering, hybrid snapshots, structured diffs, timestamped history, and IPC
attribution hooks.

It is built first for development, tests and CI, where it answers:

- *Does our module leak globals, handlers or settings when it loads?* (`bin/check.q`, below)
- *What did loading that script leave behind?*
- *Does this function do anything besides return its result — or change things before it throws?*

and, with some care about cost (see [Things to know](#things-to-know)), in live processes:

- *Why does UAT behave differently from prod, and what are the exact config differences?*
- *Who redefined a function or changed a setting over IPC while the process was running?*
- *When did `.cfg.timeout` change over the last hour?*

```q
q)st:use`di.state
q)st.setstate`before
q)\l legacyutils.q
q)st.setstate`after
q)select ns,name,kind,change,detail from st.explain st.collapse st.comparestate[`before;`after]
ns name     kind change  detail
---------------------------------------------------------------------
.  .lu      ns   added   "namespace added"
.  fmt      var  added   "added fn {[x] :-3!x;}"
.  lastload var  added   "added 2026.12.22D01:08:24.593390599"
.z .z.pg    var  added   "added fn {[x] .lu.log,:enlist x;:value x;}"
.z .z.zd    var  added   "added list[7h] (count=3)"
\  \P       sys  changed "7i -> 3i"
\  \c       sys  changed "25 80i -> 50 500i"
```

## Installation

`di.state` follows the [kdbx-modules](https://github.com/DataIntellectTech/kdbx-modules) layout.
It is loaded as `di.state`, so put this directory at `di/state` in a folder on your `QPATH`:

```bash
# alongside the other Data Intellect modules
cp -r state ~/kdbx-modules-main/di/state
export QPATH=${QPATH}:~/kdbx-modules-main/

q
q)st:use`di.state
q)st.version
"0.2.0"
```

You need KDB-X for `use`.

## Quick start

```q
q)st:use`di.state

/ capture, do something, capture, compare
q)st.setstate`before
q)/ ... load a script, call a function, apply a patch ...
q)st.setstate`after
q)st.explain st.collapse st.comparestate[`before;`after]

/ shortcuts
q)st.lastchanges[]        / between the last two captures
q)st.sincelast[]          / since the last capture, without capturing
q)st.sincestartup[]       / since the module was loaded

/ one function call: result, trapped error (if any), and side effects
q)r:st.around[{[x] .cache.last:x;:x*2;};enlist 21]
q)r`result
42
q)r`error
""
q)st.explain r`changes

/ live monitoring: allowlist + hybrid snapshots + single-pass checkpoints
q)st.watch `.api`.cfg`.z,`$"\\"       / only walk code, config, .z and system settings
q)st.configure enlist[`maxstates]!enlist 50
q)st.checkpointsnap`t1                / capture once, diff, log to st.changelog[]
q)st.history`.cfg.timeout             / timeline of changes across saved snapshots

/ live IPC attribution (.z.pg / .z.ps)
q)st.audit`handlers`mode!(`pg;`hybrid)
q)st.changelog[]                      / includes ts, user, handle, query, detail
q)st.unaudit[]
```

## Examples

Each script in [`examples/`](examples) runs on its own and prints its output, with or without a
terminal. Run them from the repo root with `di.state` on your `QPATH`.

| Example | Use case | Functions used |
|---------|----------|----------------|
| [`bin/check.q`](bin/check.q) on [`fixtures/di`](examples/fixtures/di) | **Check that modules load cleanly.** Loads a tidy module and a leaky one, each in a fresh q, and lists what the leaky one changed: a root global, a new namespace, `.z.pc`, a redefined `.Q.fmt`, and `\c`. | `setstate` `comparestate` `collapse` `explain` |
| [`01_auditscriptload.q`](examples/01_auditscriptload.q) | **Audit a script before trusting it.** Loads an inherited utility script between two captures and explains every global, `.z` handler, and system setting change. | `setstate` `comparestate` `collapse` `summary` `explain` |
| [`02_functionsideeffects.q`](examples/02_functionsideeffects.q) | **Find hidden side effects (even when a function crashes).** Checks an end-of-day routine, traps an error in a failing function to show partial mutations, and builds a `pure` assertion helper. | `around` `explain` |
| [`03_configdrift.q`](examples/03_configdrift.q) | **Compare config across processes or restarts with real diffs.** Saves a hybrid snapshot of "prod" to disk and compares "uat" against it. Two processes always differ in data, start time and port, so it first shows everything that differs, then narrows the report to config and system settings to get exact value diffs (`30000 -> 5000`). | `setsnapshot` `savestate` `loadstate` `summary` `watch` `ignore` `explain` |
| [`04_changemonitor.q`](examples/04_changemonitor.q) | **Watch a live process over time.** Uses capture-time `ignore`, bounded retention (`maxstates`), and single-pass `checkpointsnap` on a timer to log function redefinitions, setting changes, and stray globals without touching hot data tables. | `ignore` `configure` `checkpointsnap` `changelog` `snapshots` `explain` |
| [`05_ipcaudit.q`](examples/05_ipcaudit.q) | **Who changed this process over IPC?** Runs as a service, starts a real client q process that connects as two users (`alice`, `bob`), and logs each sync, async and functional query that changed config or code, with user, handle, query and detail. | `watch` `audit` `unaudit` `changelog` `tocsv` |

```bash
q bin/check.q -dir examples/fixtures/di -q     # exits 1: the leaky module is dirty
q examples/01_auditscriptload.q -q
q examples/02_functionsideeffects.q -q
q examples/03_configdrift.q -save /tmp/prod.st -q
q examples/03_configdrift.q -compare /tmp/prod.st -env uat -q
q examples/04_changemonitor.q -q
q examples/05_ipcaudit.q -q
```

Output from `bin/check.q` on the fixtures:

```
module            result
leaky             5 change(s)
tidy              clean

== leaky
ns name       kind change  detail
--------------------------------------------------------------------------------------
.  .util      ns   added   "namespace added"
.  lastloaded var  added   "added 2026.12.22D02:25:32.313149847"
.Q .Q.fmt     var  changed "k){$[x<#y:f[y;z];x#\"*\";(-x)$y]} -> {[x;y;z] :string z;}"
.z .z.pc      var  added   "added fn {[h] -1\"closed \",string h;}"
\  \c         sys  changed "25 80i -> 50 300i"
```

Output from the uat run of example 03:

```
== everything that differs, per namespace
ns  | nsadded nsremoved added changed removed
----| ---------------------------------------
.   | 0       0         0     1       0
.app| 0       0         0     1       0
.cfg| 0       0         1     2       1
\   | 0       0         0     2       0

== config and system settings only
ns   name         kind change  detail
----------------------------------------------
.cfg .cfg.alerts  var  removed "removed `ops"
.cfg .cfg.debug   var  added   "added 1b"
.cfg .cfg.env     var  changed "`prod -> `uat"
.cfg .cfg.timeout var  changed "30000 -> 5000"
\    \t           sys  changed "1000i -> 0i"
```

## API at a glance

The full reference is in [state.md](state.md).

| Capture | |
|---------|-|
| `setstate[name]` | Capture a full state under `name` (holds references to values). |
| `setsnapshot[name]` | Capture a **hybrid snapshot**: small values (≤ `valuelimit`) detached from live refs; large values fingerprinted with table schema metadata. |
| `setfingerprint[name]` | Capture a pure fingerprint (zero references, no raw values). |
| `addstate[name;state]` | Register a state taken elsewhere (disk or IPC). |
| `getstate[]` / `snapshot[s]` / `fingerprint[s]` | Capture or convert a state without saving it. |
| `statenames[]` / `snapshots[]` / `dropstate[name]` | List saved states, inspect snapshot metadata (`ts`, `mode`, `nvars`, `dur`), or forget one. |

| History & checkpoints | |
|-----------------------|-|
| `checkpoint[name]` / `checkpointsnap[name]` / `checkpointfp[name]` | Single-pass capture, diff against the last capture, save, and append to `changelog`. Changes `audit` already logged are not logged again. |
| `history[target]` | Timeline of changes across all saved states (optionally filtered to a name or namespace). |
| `changelog[]` / `clearchangelog[]` | Audit log of all checkpoint and IPC mutations (`ts`, `snap`, `user`, `handle`, `query`, `detail`). |

| Report & explain | |
|------------------|-|
| `comparestate[name1;name2]` / `diff[s1;s2]` | Compare any two states (any mix of full, hybrid, and fingerprint). |
| `lastchanges[]` / `sincelast[]` / `sincestartup[]` | Compare against the last captures, or against startup state. |
| `around[f;args]` | Run `f . args` trapping errors; returns `` `result`error`changes ``. |
| `explain[report]` | Add a human-readable `detail` column (fn diffs, dict key diffs, table row/schema deltas, fp diffs). |
| `dictdiff[d1;d2]` | Key-level diff table between two dictionaries. |
| `collapse[report]` / `summary[report]` | Fold new/deleted namespaces to one row, or count changes per namespace. |

| Filter (capture-time & report-time) | |
|-------------------------------------|-|
| `ignore[names]` / `unignore[names]` / `ignored[]` | Skip names/namespaces during capture **and** hide them from reports. |
| `watch[names]` / `unwatch[names]` / `watched[]` | Allowlist: only walk and report matching names/namespaces (empty = everything). |

| Observability, persistence & config | |
|-------------------------------------|-|
| `audit[opts]` / `unaudit[]` / `auditing[]` | Wrap `.z.pg`/`.z.ps` (and `.z.ph`/`.z.pp`/`.z.ws` if defined) to log mutations with `.z.u`, `.z.w`, query, and optional `onchange` callback. |
| `savestate[path;x]` / `loadstate[path;name]` | Save/load snapshots to disk (full states are converted to hybrid automatically). |
| `tojson[report]` / `tocsv[report]` | Export reports or `changelog[]` safely as JSON or CSV. |
| `config[]` / `configure[dict]` | Inspect or update runtime settings (`hashlimit`, `valuelimit`, `evalviews`, `maxstates`, `maxhistory`, `captureenv`, `capturehandles`, `capturememlimit`, `aroundmode`). |

## Checking that modules load cleanly

`bin/check.q` loads each module in a fresh q between two captures. It reports anything the load
changed besides the module's own namespace under `.m` and the name it was loaded into: globals,
other namespaces, `.z` handlers, redefined built-ins in `.q`/`.Q`, and system settings. It exits 1
if any module is dirty or fails to load, so you can run it in CI.

```bash
q bin/check.q -q                             # every module beside this one
q bin/check.q -dir path/to/di -q             # every module in another directory
q bin/check.q -dir path/to/di -mod qsp os -q # only these
```

```
module            result
clienttracking    2 change(s)
memstats          clean
timer             clean
```

## Viewing a changelog

[`viewer/index.html`](viewer/index.html) is a self-contained page for browsing a changelog: one
row per user on a timeline, filters by change, kind and text, and each change's query with its
before and after values side by side, differences marked. Open it in a browser from disk. It
starts with sample data from [`viewer/sample.q`](viewer/sample.q) (an audited service and a client
that connects as five users); load your own with **Open JSON…**, a drop, or a paste:

```q
q)`:changelog.json 0: enlist st.tojson st.changelog[]
```

`st.history` output works too; with no `user` column the rows are grouped by snapshot.

## Things to know

- **The built-in namespaces are left out by default.** `.q`, `.Q`, `.h`, `.j` and `.o` hold
  hundreds of functions that almost never change, and walking them made up most of the cost of a
  capture. ``st.unignore`.Q`` brings one back; `bin/check.q` checks them all.
- **Loading the module holds no references to your data.** The `startup` capture is a hybrid
  snapshot, so loading `di.state` into a process with large tables does not make the next insert
  copy them. The same goes for the changelog: whatever mode a change was captured in, the log
  keeps small values detached and large ones fingerprinted.
- **Capture-time filtering keeps hot data untouched.** Both `ignore` and `watch` filter inside
  `walk` before reading views, computing attributes, hashing, or holding references. In live
  processes, use `watch` on code/config/handlers (or `ignore` on hot data tables).
- **Use `setsnapshot` / `checkpointsnap` in live processes.** `setstate` holds references to
  live objects, which keeps replaced values alive and triggers copy-on-write duplication on the
  next `insert`/`update` to a referenced table. Hybrid snapshots detach small values and
  fingerprint large ones so zero live references are held.
- **Hybrid snapshots and fingerprints can miss some changes to large values.** Values above
  `hashlimit` (10MB serialised by default) are fingerprinted without an MD5, so a change that
  keeps the count, size, schema and attributes the same — rewriting prices in place, say — is not
  seen. Values between `valuelimit` and `hashlimit` are serialised and hashed on every capture,
  which costs time on a big process. Ignore hot tables, or raise `hashlimit` if you need to see
  such changes and can pay for the hashing.
- **`audit` costs two captures per query.** On a process with a `watch` list on code and config
  this is around a millisecond; the system settings are about 0.6ms of it, because each is a
  `system` call. Auditing never changes what a query returns: if capturing or logging fails, the
  query still runs and the failure goes to stderr. That includes multithreaded input mode
  (negative `-p`), where handlers cannot write globals, so nothing is logged there. `unaudit`
  leaves a handler alone if something replaced it after `audit`.
- **`around` takes full captures by default.** They see every change, but they hold references,
  so if the function writes to a large table, q copies it first. Set `aroundmode` to `` `hybrid ``
  with `configure`, or `ignore` the table.
- **Views are not evaluated by default.** `evalviews` defaults to `0b`, recording view
  definition strings without triggering expensive view computation. Set `evalviews:1b` via
  `configure` if you want evaluated view values instead.
- **Some names are never reported.** The module's own namespace is never captured. `.z.ex` and
  `.z.ey` (set by the debugger) are ignored by default. `\S` (the random seed) is not captured.

## Tests

```q
q)k4unit:use`di.k4unit
q)k4unit.moduletest`di.state
```

## Layout

```
init.q        the module
state.md      full reference documentation
test.csv      k4unit tests
VERSION       module version, exposed as st.version
bin/check.q   checks that modules load cleanly (CI)
examples/     runnable use-case scripts, with fixtures
viewer/       changelog viewer page, and the script that makes its sample data
```
