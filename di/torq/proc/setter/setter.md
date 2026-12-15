# di.torq.proc.setter

The AnyCache setter process type. It builds caches from queries sent through the gateway and writes them to
disk as AnyMap files. In static mode it does this on a timer; in request mode it builds the newest cache
request when triggered. It serves the newest completed build over IPC, and flushes old builds every hour.

Ported from `TorQ/code/processes/setter.q`. The getter side, which any process loads to read a static build or
write a request, is the separate module `di.anycache`; see `di/anycache/anycache.md`.

## Dependencies

- Injected: `log` (`info`, `warn`, `error`), `timer` (`addjob`) and `servers` (`startup`, `gethandlebytype`). `init`
  errors if one is missing or lacks those functions, and is idempotent. The setter sets no `.z.*` handler, so it
  needs no `handlers`.
- Loaded with `use`: `di.util.cfg` (reading settings), `di.os` (deleting folders, Windows paths) and
  `di.eodtime` (today's date for request queries).
- Root: the gateway must answer `.gw.asyncexecjpt`. The setter reaches it through `servers`' `gethandlebytype`,
  and the gateway reaches the rdb and hdb.

## Config

`init` takes the settings dict `di.torq` builds from the setter's settings files. The defaults are in
`di/torq/settings/setter.q`; a key left out of the config takes the default in this table.

| key | default | meaning |
|---|---|---|
| `mode` | `"static"` | `"request"` builds a cache when asked to; any other value is static, built on a timer |
| `interval` | none, **required in static mode** | time between static builds, e.g. `0D00:05`; a bare number is seconds |
| `cachestokeep` | `3` | request mode: main cache builds, and cache requests, kept on disk |
| `maxresultmb` | `1024` | most MB a component cache query may return, and most MB that may be saved |
| `maxrows` | `10000000` | most rows a component cache query may return from each server |
| `querytimeout` | `0D00:01:00` | longest a query may take before the gateway times it out |
| `maxdatespan` | `7` | request mode: most days a query may cover, counting both ends, and most dates it may list |
| `flushhours` | `24` | hours a build or request is kept before the hourly flush deletes it |
| `connections` | `` `gateway`rdb `` | processes `servers` connects to; a symbol, a symbol list or space-separated text |
| `startupdeps` | `` `gateway `` | processes `di.torq` waits for before the setter starts serving |
| `startupdepsleep` | `1` | seconds between those checks |
| `startupdepcycles` | `3` | checks before it gives up |
| `rolltimezone`, `datatimezone`, `rolltimeoffset` | `di.eodtime`'s | optional; passed to `di.eodtime`, which decides what "today" is in request queries |

`procname` (a symbol, set by `di.torq`) names a claim file in the component folders (see the disk layout).
`startupdeps`, `startupdepsleep` and `startupdepcycles` are read by `di.torq` before `init`, not by the setter.

The `anycache` key is a dict, the "anycache section" in `init`'s errors. It holds what the getter shares:

| key | meaning |
|---|---|
| `cachename` | name of the cache; static builds live under `<cacherootdir>/<cachename>` |
| `asyncprocessname` | prefix of the folders that hold cache requests |
| `cacherootdir` | folder the caches are written to; a relative path resolves under `TORQXDATAHOME`, and under `TORQXAPPHOME` when that is not set |
| `componentcaches` | a dict with one entry per component cache, holding its `datasource` and `staticmode` |

All four keys are required, and `cachename`, `asyncprocessname` and `cacherootdir` may be strings or symbols.
A component cache's `datasource` is the server types its static query runs on, such as `"rdb"` or `"rdb, hdb"`,
and `staticmode` is that query. `init` does not check the entries: a component without a `datasource`, or
without a `staticmode` in static mode, fails when it is built, with the error `type`.

In an app these go in `appconfig/settings/setter.q`, or `setter1.q` for one instance, on top of the defaults, as
described under Setting up an app below. For example:

```q
mode:"static"
interval:0D00:05
anycache:`cachename`asyncprocessname`cacherootdir`componentcaches!("myfirstcache";"asynccache";"anycachedata";`cache1`cache2!(`datasource`staticmode!("rdb";"select by sym from trade");`datasource`staticmode!("rdb";"select by sym from quote")))
```

## Setting up an app

An app adds three things for the setter to run, as in TorqX-POC:

1. `appconfig/settings/setter.q`: the `anycache` setting must be here, on one line, as `di.util.toml` can't read
   its nested `componentcaches`. The other settings can go in `setter.q` or `setter.toml`, as for other
   processes, with the `.toml` winning if both set a key. Set `interval` for static mode, and `mode:"request"`
   for request mode. The example is under Config above.
2. `appconfig/process.csv`: a `setter` row, such as `localhost,5316,setter,setter1,1,`.
3. `deps.toml`: `di.torq.proc.setter`, `di.torq` (a release that has the `setter` proctype) and `di.eodtime` (a
   release that exports `getday`), each at its minimum version. Add `di.anycache` too if the app uses the getter.

A gateway, with the rdb and hdb behind it, must already be running (see Dependencies). The setter waits for it
(`startupdeps`), so start the gateway first.

**Known issue:** with the gateway's `permissioned = true` the setter hangs. TorQ's gateway does the same, and it
is tracked separately.

## Root names

Published under TorQ's names so IPC clients, such as a KX Dashboard, work unchanged:
`.anycache.setter.detectandwritecache`, `.anycache.setter.flushcaches`, `.anycache.setter.getcache`,
`.anycache.setter.cachebuilds` and `.anycache.setter.latestcache`. `init` sets them before the timers and
connections, so they exist even if connecting fails.

## Exports

| function | description |
|---|---|
| `init[config;deps]` | store the config, publish the root names, add the timers and connect |
| `detectandwritecache[]` | build the caches now; what the static timer runs, and what triggers a request build |
| `flushcaches[]` | delete builds and requests older than `flushhours`; what the hourly timer runs |
| `getcache[component]` | a component cache's data from the newest completed build; a keyed table comes back unkeyed |
| `cachebuilds[]` | one row per build on disk, newest first: `build`, `start`, `end`, `componentcaches`. A build with no `end` is running or failed |
| `latestcache[]` | the path of the newest completed build, or the null symbol if there is none |
| `version` | module version |

`getcache`, `cachebuilds` and `latestcache` read the disk each time, so they work in either mode.
`getcache` signals `no completed cache build on disk` before the first build completes.

## What `init` does

1. Checks `deps`, then returns "already initialised" if it has run before.
2. Checks the config: the `anycache` section and its four keys, and `interval` in static mode. Each failure
   is an error naming `di.torq.proc.setter` and the key. Every value is converted before any is stored, so a
   bad value leaves the module untouched.
3. Stores the config, starts `di.eodtime`, and publishes the root names.
4. Static mode only: adds the job `setterbuild`, which runs `detectandwritecache` every `interval`, the first
   run a second after `init`.
5. Adds the job `setterflush`, which runs `flushcaches` every hour, the first run an hour after `init`.
6. Calls `servers`' `startup` with the config and the `connections` list.

Both jobs use `di.timer`'s mode 3: the next run is one period after the previous run ends, as in TorQ's
`.timer.repeat`.

A second `init` adds no jobs. If `startup` fails, the error is signalled after the jobs are added. A retry returns
"already initialised", so the connection is not retried.

## Static and request mode

A build is one run that saves every component cache; in request mode it is made for one request.

**Static.** Each run of `detectandwritecache` starts a new main build when there is none, or when the newest is
older than `interval` minus 3 seconds (see the quirks below), and otherwise resumes the newest. For each component
cache that has no `end` yet it sends the `staticmode` query to the gateway, with the `datasource` as the server
types, and saves the result. When every component is saved the build is completed: its `end` is written, the
`<cachename>` link moves to it, and everything else in the cache folder is deleted except the request folders.

**Request.** There is no timer for builds. A request is written by `di.anycache`'s `requestnewcache` as the
`args` file of an `<asyncprocessname>_<timestamp>` folder, and a call to `detectandwritecache[]` (usually
`(neg h)".anycache.setter.detectandwritecache[]"` over IPC) builds the newest request. The query for each
component comes from `args`, and its server types from its dates: the hdb for any date before today, the rdb
for today, both for a range that spans them. The rdb is sent the query with its date filter dropped. When the
build completes the setter keeps the newest `cachestokeep` builds and the newest `cachestokeep` requests, and
deletes the rest. Request mode makes no `<cachename>` link.

A request query must be a select, as a qsql string or as a functional select, that filters on `date` first, with
`=`, `in` or `within`, on valid dates, not all in the future, covering at most `maxdatespan` days. Otherwise the
component is not built and the reason is logged as an error. A query that is neither a string nor a list is
rejected as "is not a qsql string or a functional select".

A functional select is the list `(?;table;where;by;columns)` with the arguments `?[t;c;b;a]` takes, already
evaluated, so symbol literals are enlisted. Raw `parse` output is not accepted: its where clause has an extra
level, and the date check signals `type`.

If a component fails, this run's component folders are removed and no `end` is written. The setter logs the
error `main cache build failed, not completing <build>`. In static mode the next run resumes that build, or
starts a new one as described above. In request mode the next run starts a new build.

## Limits

| where | what is enforced |
|---|---|
| setter, before the gateway | request queries: a qsql string or functional select filtering on a date, within `maxdatespan` days |
| rdb or hdb, before the reply | the result against `maxrows` and `maxresultmb`, by `limitquery`, which wraps the query |
| gateway, while waiting | `querytimeout` |
| setter, before saving | the joined result against `maxresultmb` |

## Disk layout

```text
<cacherootdir>/<cachename>/
├── <cachename>_<timestamp>/           a main build, static or request
│   ├── start                          the time the build started
│   ├── end                            the time every component was saved
│   └── <component>/                   one folder per component cache
│       ├── start                      the time the component started
│       ├── end                        the time the component was saved
│       ├── <procname>                 a claim by this setter process
│       ├── data                       the result, an AnyMap file
│       └── data#, data##              its companion files, when the data needs them
├── <cachename>                        static mode: a link to the newest completed build
└── <asyncprocessname>_<timestamp>/    request mode: one folder per request
    └── args                           the request, from requestnewcache
```

AnyMap files keep their companion files with `#` and `##` suffixes, so copy or move them together. On Linux
the link is made with `ln -sfn`, and on Windows with `mklink /J`, replacing the old junction.

## Flushing

`flushcaches` runs hourly in both modes and deletes every entry in the cache folder older than `flushhours`.
On Linux age is the file's modification time, from `find -mmin` with the hours rounded to whole minutes. Windows
has no `find`, so age is the entry's `end` token, else its `start` token, else the timestamp in its name.

## Quirks kept from TorQ

These are as TorQ behaves, so a TorQ setup moves over unchanged:

- Any `mode` other than the exact string `"request"` is static, so a misspelt mode builds on a timer.
- The date check on a string reads the query text: it must contain `where date in`, `where date =` or
  `where date within`, with single spaces, so the date must be the first constraint. Otherwise it is rejected as
  not filtering on a date first.
- `maxresultmb` and `flushhours` are used as given, not cast, so set them as numbers. `cachestokeep`, `maxrows`,
  `maxdatespan` and the timespans are converted, and a bad value is an error naming the setting.
- Static `completecache` deletes every entry in the cache folder except the newest build, the `<cachename>`
  link and the `<asyncprocessname>_*` folders, including any unrelated file or folder kept there.
- `maxdatespan` limits the number of dates listed as well as the days spanned, so a query that lists one date
  eight times is rejected, with the message "spans 1 days, over the maxdatespan of 7".
- A `datasource` of `"rdb, hdb"` is queried as hdb then rdb, because the setter swaps that one order. Any other
  order is used as written.
- Queries are not otherwise checked. A static query, and a request query that passes the date rules, are
  evaluated as written on the rdb or hdb.
- The setter waits for the gateway's reply with a synchronous read, so it is blocked until the reply or the
  gateway's `querytimeout` error arrives.
- A new static build starts when the newest started more than `interval` minus 3 seconds ago. The slack is in
  `getlatestcache`.
- No `<cachename>` link is made in request mode; static mode makes it on Linux and on Windows (see Disk layout).
- No permission grants are added for `.gw.asyncexec*` or `.anycache.*` in `di/torq/permissions/default.q`, as
  TorQ's `config/permissions` has none for anycache.

## Differences from TorQ

- TorQ read `cacheconfig.json`, with the cache keys at the top and the tunables under `setter`. The tunables
  are now top-level settings, with defaults in `di/torq/settings/setter.q`, and the cache keys are the
  `anycache` setting. The `-cacheconfig` command-line option is gone. JSON keys that TorQ's setter and getter
  never read (`analytic`, `compression` and `getter.interval`) are not carried over.
- `interval` has no default. `init` errors in static mode if it is not set, and the message names it.
- A missing dependency, section or key is an error from `init` that names the module and the key.
- A relative `cacherootdir` resolves under `TORQXDATAHOME`. TorQ used it as written, so it was relative to the
  working directory.
- The log, timer and servers come in through `init`, not from `.lg`, `.timer` and `.servers`. TorQ's two
  `.timer.repeat` calls are `addjob` calls in mode 3.
- The connections are the `connections` setting, `` `gateway`rdb `` by default. TorQ set `.servers.CONNECTIONS`
  to the same value in `config/settings/setter.q`.
- `.api.add` is dropped: the setter's functions are not registered with `.api`.

## Logging

The setter logs under the context `anycache`, as TorQ does:

- `starting new main cache build <path>` or `resuming main cache build <path>`
- `component caches to build: <names>` (or `none`)
- `requesting data for component cache <name> from <servers>`
- `saving data for component cache <name> to <path>` and `data save completed for component cache <name>`
- `main cache build completed <path>`
- errors: `cache build failed for component cache <name>: <error>`,
  `main cache build failed, not completing <build>`, the gateway and size failures, and the request-query
  rejections above

## Testing

```q
q)k4unit:use`di.k4unit
q)k4unit.moduletest`di.torq.proc.setter
```

`test.csv` (275 tests) runs from the repo root, one suite per q process. The log, timer and servers are mocks
that record their calls, so `init` is tested without `di.torq`. The gateway query runs against a real second q
process on a free local port that answers `.gw.asyncexecjpt` as TorQ's gateway does; the suite starts and stops
it. The shell commands that link a build are captured, so the Windows junction commands are checked on Linux.
Fixtures go to `/tmp/di_setter_k4unit` and `/tmp/di_setter_k4unit_peer` and are removed afterwards.

## Example

```q
setter:use`di.torq.proc.setter
logging:use`di.util.log
config:`procname`interval`anycache!(`setter1;0D00:05;
  `cachename`asyncprocessname`cacherootdir`componentcaches!("myfirstcache";"asynccache";"/data/anycache";
    (enlist`cache1)!enlist `datasource`staticmode!("rdb";"select by sym from trade")))
/ di.torq injects the real timer and servers; these stand-ins just accept the calls
deps:`log`timer`servers!(logging.logdict`log;
  (enlist`addjob)!enlist {[id;f;p;per;m;o]};
  `startup`gethandlebytype!({[c]};{[t;s]0Ni}))
setter.init[config;deps]
```

On the running setter, over IPC or locally:

```q
.anycache.setter.detectandwritecache[]
.anycache.setter.cachebuilds[]
.anycache.setter.latestcache[]
.anycache.setter.getcache`cache1
```
