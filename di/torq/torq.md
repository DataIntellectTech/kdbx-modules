# di.torq

The process orchestrator - the single entry point every TorqX process goes through,
whether it's a built-in process type (a `di.*` module, like `di.torq.proc.hdb`) or a custom one
(a plain file under the app's own `code/processes/`). Resolves who this process is,
builds its config from the settings cascade, builds its injected dependencies, and
starts the right process type - all through one call: `init[proctype;procname;
overrides]`.

This is TorqX's analogue of legacy TorQ's `torq.q`, but narrower in scope: the
launcher-side responsibilities (parsing a command line, actually starting a q
process, supervising start/stop across a whole `process.csv`) live in
`di/torq/bin/torqx_init.q` and `di/torq/bin/torqx.sh` instead - two deliberately thin
files that call into `di.torq.init` rather than duplicating what it does. Everything
below is `di.torq`'s own job; see the note at the end for how the launcher fits in.

## Design

### Identity resolution

`init`'s first job is figuring out `proctype`/`procname`, via `resolveidentity`:

```q
resolveidentity:{[proctype;procname]
  $[(null proctype) or (null procname);
    autodetect[];
    `proctype`procname!(proctype;procname)]
  }
```

Both-or-neither - there's no partial mode where one is given explicitly and the other
auto-detected. If either is null, `autodetect[]` reads `process.csv` (from
`TORQXAPPCONFIG`) and matches it against this session's own listening port
(`` system"p" ``), with host as a tiebreaker (own hostname → own IP → `` `localhost ``,
case-insensitive) - ported from legacy TorQ's `torq.q`'s `readprocfile`, scoped down
(no envvar substitution in the CSV, no `-procfile` override, no FinSpace host
handling). If autodetection narrows to exactly one candidate and no port was given yet
(`` system"p" `` was `0i`), `autodetect` binds the port itself (`` system"p ",string
port ``) rather than requiring it to already be set - so `torqx -p 5560` alone is
enough, you don't have to separately track which port belongs to which row.

Fails fast, with a specific message, in both ambiguous cases:

```q
q)tq.init[`;`;()!()]
'di.torq: cannot auto-detect identity - 2 process.csv rows match this host with no port to disambiguate; pass -p or proctype/procname explicitly
```

(or `"...no process.csv row matches this host"` if the port/host combination matches
nothing at all).

### Environment variables

`TORQXHOME` is optional; the app sets the other two:

| var | what it points at | used for |
|---|---|---|
| `TORQXHOME` | the `di.torq`/framework checkout; when unset, the module search path entry that holds `di/torq` (`QPATH`'s non-empty entries, or `$QHOME/mod` when it has none, as `use` searches; with both unset, set `TORQXHOME`) | builtin settings root (`<home>/di/torq/settings`) and framework permissions root (`<home>/di/torq/permissions`) |
| `TORQXAPPCONFIG` | the app's `appconfig/` directory | app settings root (`$TORQXAPPCONFIG/settings`) and `process.csv` |
| `TORQXAPPHOME` | the app's own project root | `code/processes/{proctype}.q` (custom proctypes), and where `di.torq.proc.hdb`'s relative `dir:` settings resolve against |

### Config cascade

`roots[]` builds the two roots `di.torq.config.cascade` needs
(`` `<home>/di/torq/settings ``, `` `$TORQXAPPCONFIG/settings ``); `init` calls
`` (cc`cascade)[r 0;r 1;proctype;procname] `` and then adds the resolved
`proctype`/`procname` into the result itself, so any module (or anything it calls)
can find out who it is just by looking at its own `config` dict - no global to reach
for. See `di.torq.config`'s own docs for the 5-tier cascade itself.

It also adds `timerms`: q's own `-t` in milliseconds, or null without `-t`. q consumes `-t`, so
`cmdlinet` reads it from the full command line `.z.X`, once. The tickerplants batch on it, as TorQ's
`.z.ts` runs at `-t`, without reading the command line themselves. `torqx.sh` passes it through after
the target: `torqx.sh start stp1 -t 1000`.

### Dependency building

`buildlogdep`/`buildtimerdep`/`buildhandlersdep` each build one of the three DI
contract dependencies (`log`, `timer`, `handlers`), defaulting to `di.util.log`/`di.timer`/
`di.torq.handlers` respectively, with an override escape hatch - the `overrides` dict passed
into `init` can specify a different module name under the `` `log ``/`` `timer ``/
`` `handlers `` key. `buildtimerdep` also initializes `di.timer` itself (with the
injected `log` dep, through which di.timer logs failed jobs, and the `timerlogcall` setting as di.timer's
`logcall`) and reshapes its exported `addjob` (a dict of
`custom`/`default`/`simple` variants) down to the one signature the DI contract
expects. Each `log` function also offers its line to `publishlog` (see
[Log messages](#log-messages-logmsg)).

### Process-type dispatch

A built-in registry maps proctype → module name, `` `x → `di.torq.proc.x `` for each of `hdb`,
`tickerplant`, `rdb`, `wdb`, `gateway`, `idb`, `segmentedtp`, `chainedtp`, `housekeeping`, `discovery`,

`tickerlogreplay`, `compression`, `filealerter`, `reporter`, `monitor` and `setter`; `segmentedchainedtp` also maps to `di.torq.proc.segmentedtp`. Its
settings cascade is `default`, then `segmentedtp`, then its own `segmentedchainedtp` tier (builtin and app root alike),
then the instance, as TorQ reads `segmentedchainedtickerplant.q`; the builtin `segmentedchainedtp.q` only turns on
`subcutenabled`. With an explicit `-parentproctype` it reads that tier and `segmentedtp`'s, but not its own. Its
chained behaviour comes from the instance's own settings, e.g. `sctp1.toml`, as any other per-instance distinction does:

```q
builtin:`hdb`tickerplant`rdb`wdb`gateway`idb`segmentedtp`chainedtp`housekeeping`discovery`tickerlogreplay`segmentedchainedtp`compression`filealerter`reporter`monitor`setter!`di.torq.proc.hdb`di.torq.proc.tickerplant ...
```

If `proctype` is in `builtin`, `startbuiltin` `use`-loads that module and calls its
`init[config;deps]`. Otherwise `startcustom` loads
`` $TORQXAPPHOME/code/processes/{proctype}.q `` directly (a plain `system "l ..."`,
not `use` - custom proctypes aren't kdb-x modules, they're app code, so there's no
namespace-mangling to work around) and calls `` .{proctype}.init[config;deps] ``.
Both paths call the exact same `init[config;deps]` shape either way - a custom
proctype is indistinguishable from a built-in one from `di.torq`'s point of view.

### Application code cascade

After the process type is started, `init` calls `loadappcode[lg;config;proctype;procname]`
to load any add-on q scripts the **app** drops under `` $TORQXAPPHOME/code/<dir>/ ``. This is
the modular equivalent of TorQ's `.proc.reloadallcode` (`torq.q`) — but scaled to a **single
app code root**: the TorqX framework ships behaviour as `di.*` *modules* (loaded via `use`), so
there is no framework `code/<proctype>` tree to cascade over, only the app's.

The cascade mirrors the config cascade's shape:

| tier | directory | flag | default |
|------|-----------|------|---------|
| common | `code/common/` | `loadcommoncode` | on |
| parentproctype | `code/<parentproctype>/` | `loadprocesscode`, and `-parentproctype` given | on when given |
| proctype | `code/<proctype>/` | `loadprocesscode` | on |
| procname | `code/<procname>/` | `loadnamecode` | **off** |

So **yes, it supports per-procname customisation** just like the config cascade — but, exactly
as in TorQ (`.proc.loadnamecode` defaults `0b`), the procname tier is **off by default** and
opt-in via `loadnamecode:1b` in that process's settings. Each flag is read from the merged
config (so it's overridable per-process in settings). `-parentproctype` (TorQ's 4th tier, read
from the command line as `torq.q:376-380` and stamped into config as a symbol atom, null if not
given) adds a `{parentproctype}` settings tier between `default` and `{proctype}`, and loads
`code/<parentproctype>/` between `common` and `<proctype>`, gated by `loadprocesscode` as `torq.q:643`.
It is a reserved flag, not a config override. Proctypes `sort` and `sortworker` still run
`di.torq.proc.wdb` with `settings/sort.q` and `settings/sortworker.q`; `-parentproctype wdb` adds
only what an app puts in a `wdb` settings tier or `code/wdb/`.

Within a directory, files load in this order: an optional `order.txt` (one filename per line)
is loaded first, then the remaining `*.q`/`*.k` files alphabetically — matching TorQ's `loaddir`.
A missing directory is a silent no-op. Files are loaded with a **plain `system "l"` (not `use`)**,
so their definitions land in whatever namespace their own `\d` directives choose: a bare app
query file like `code/rdb/examplequeries.q` (no `\d`) lands at **root**, callable as
`countbysym[…]` — which is the whole point (the tickerplant can't call a module-mangled `upd`,
and an operator can't call a mangled query fn). This is the same load mechanism `startcustom`
already uses for `code/processes/`.

App code loads **after** the process module's `init` (so it can reference the module's tables and
state) and **before** the `.run` hook (so an app file may define/override `` .<proctype>.run ``).

After `.ps.initialise[]` and connections, `init` runs any functions a process queued with
`.proc.addinitlist[(func;arg)]` (`.proc.initlist`), then empties the list.

### Waiting for peers at startup (optional)

A process can wait for the proctypes it needs before it finishes init and starts serving. A gateway
set up this way never takes a query while one of its backends is still starting:

```toml
startupdeps = "rdb hdb idb"    # or ["rdb","hdb","idb"]; .q: startupdeps:`rdb`hdb`idb
startupdepsleep = 1            # seconds between checks
startupdepcycles = 60          # checks before init fails; 0W waits forever
```

After connections are started, `init` passes these to `.servers.startupdepcycles` (TorQ's
own mechanism), which retries the connections until every listed proctype is connected. If they
are not all connected after `startupdepcycles` checks, init fails with `<procname> cannot connect to
<proctype>` and the launcher exits 3. An empty `startupdeps`, the default, skips the wait, and so
does connection tracking being off (`enabled = false`).

The wait blocks q, so the process does not act on SIGTERM until it ends. `torqx.sh stop` sends only
SIGTERM, which is why the default is a bounded 60 checks rather than `0W`.

### The `.run` post-init hook

After starting the process type and loading app code, `init` calls `runhook[proctype;overrides]`:

```q
runhook:{[proctype;overrides]
  if[`norun in key overrides;if[overrides`norun;:()]];
  ns:`$".",string proctype;
  if[`run in key ns;(get `$".",(string proctype),".run")[]];
  }
```

If the process type published a `` .{proctype}.run `` function - the same
"publish at a real root name" convention `di.torq.proc.hdb` uses for `.hdb.reload` - it gets
called automatically, with no proctype-specific knowledge anywhere in `di.torq`
itself, the launcher, or `torqx.sh`. This exists so a process type can have its own
one-shot startup action (the sample loader's `loadall` - aliased as `run:loadall` in
`code/processes/loader.q` - reads its landing directory and loads it, right after
init) without the generic launcher needing to know that loaders, specifically, need
an extra call after `init` that hdb processes don't. Skipped entirely if
`overrides[`norun]` is set - see `di/torq/bin/torqx_init.q`'s `-norun` flag.

### Query logging (optional)

> ⚠️ **Known limitation — read this before adding anything that binds `.z.*`.** Query logging wraps the `.z.*` handlers
> by **direct assignment**, because that is how `di.querylog` (used unmodified from kdbx-modules
> `main`) works; it does not register through `di.torq.handlers`. `di.torq.init` therefore wires it
> after the process module, app code and client tracking have bound their handlers, and before
> zpsignore (see below). That works today
> because no built-in process type owns `.z.pg` or `.z.ps`.
>
> **If anything claims a phased event's `exec` after startup, logging for that event silently drops
> to zero, with no error.** That includes a permissions module, a gateway auth layer, or app code
> registering `.z.pg` through `di.torq.handlers` at runtime: `di.torq.handlers` rebinds the event
> over the wrapper. Removing an `exec` owner has the same effect, because the event is `\x`-restored
> to the kdb+ default. After any change to what binds `.z.*`, check that every event is still
> logging:
>
> ```q
> q)select count i by zcmd from (use`di.querylog)[`getusage][]
> ```
>
> The proper fix is to log through `di.torq.handlers`, which needs a way to observe `exec` failures
> and to attach to an event nobody owns. That is an open design question for `di.torq.handlers`,
> not something implemented here.

On by default, as TorQ's `.usage` is: `settings/default.q` declares a `querylog` section with the
values below, and the tickerplant, chainedtp, segmentedtp and compression settings turn it off, as
TorQ's do. Because the section is declared, the command line can change it (`-querylog.enabled 0`). A
process or app overrides it with a `[querylog]` section in its `.toml` or `.q` settings; the section
replaces the default one, so keys it leaves out take the defaults below.

```toml
[querylog]
enabled = true            # enabled=false, or a section without enabled, is a silent no-op
level = 3                 # 0 none, 1 errors, 2 + completions/opens/closes, 3 + a "before" row per query
logtomemory = true        # in-memory table: (use`di.querylog)[`getusage][]
logtodisk = true          # pipe-delimited querylog_<procname>_<date>.log
dir = "logs"              # disk-log dir, relative to TORQXAPPHOME or absolute
localtime = false         # UTC (.z.p), matching the tickerplant's time stamping
ignorelist = ["upd", ".u.upd"]   # async (.z.ps) message heads that are NOT logged
flushtime = 86400         # seconds of in-memory history kept; 0 disables the flush job
flushinterval = 1800      # seconds between flushes (a job on the injected timer)
```

- **Events wrapped:** `.z.pw .z.po .z.pc .z.wo .z.wc .z.ws .z.pg .z.ps .z.ph .z.pp .z.exit`. `.z.pi` is
  not wrapped, unlike TorQ's `.usage`.
- **`ignorelist` applies to async (`.z.ps`) messages only**, which is `di.querylog`'s own rule. The
  default covers the tickerplant→rdb/wdb stream of `` (`upd;t;x) `` messages. Without it every tick
  message would be logged, twice at level 3. Each name matches both a symbol head (`` `upd ``, what
  `di.pubsub` sends) and a string head (`".u.upd"`, what a feed may send). A feed that publishes
  **synchronously** goes through `.z.pg` and **is** logged. For example, a feed that calls
  `h(".u.upd";…)` on a sync handle has every batch logged when query logging is on for its tickerplant.
- **Timer jobs are logged unless `timerlogcall` is off.** `timerlogcall` (default `true`, as TorQ's
  `.timer.logcall`) runs every di.timer job through the 0 handle, so with query logging on each job
  is logged as a `.z.ps` message from handle 0. `ignorelist` can't skip them: their head is di.timer's
  internal `execute` function, not a name. Set `timerlogcall = false` in the settings to run jobs
  directly and keep them out of the query log.
- **Wiring happens once per process.** `di.querylog`'s own `init` isn't idempotent (a second call
  wraps its own wrappers and every query logs twice), so if `di.torq.init` runs again in the same
  process it logs a message and skips wiring.
- **The disk log rolls daily**: a timer job calls `di.querylog`'s `rolllog` at midnight (UTC, or local
  time with `localtime = true`, as the file names are dated). In-memory rows are trimmed by the flush job.
- **Old disk logs are not deleted.** Each process writes a file a day, so add a rule to the app's
  `appconfig/housekeeping.csv`, e.g. `rm,{TORQXAPPHOME}/logs/,querylog_*.log,,10,0,0` to remove them after 10
  days (TorQ's default housekeeping removes every `*.log` in its log folder after 10 days).
- **Reading it:** inside the process run `` (use`di.querylog)[`getusage][] ``, or send that
  expression over IPC as a query string.
- **Differences from TorQ's `.usage`:** no `proctype`/`procname` columns, and `.z.pi` not logged.

### Slow-subscriber cutoff

`di.subcut` is wired on **every** process, after client tracking, and does nothing unless
`subcutenabled` is set. As in TorQ, it is on by default only for `segmentedchainedtp`
(`settings/segmentedchainedtp.q`). When on, a timer job checks each handle's send queue every
`subcutcheckfreq` and closes a handle that is over `subcutmaxsize` bytes for `subcutbreachlimit`
checks in a row, then calls `.z.pc` for it (the `di.torq.handlers` dispatcher) so the usual
close-time cleanup runs. It is TorQ's `subscribercutoff.q`; see `di/subcut/subcut.md`.

### Client tracking and zpsignore

`di.torq.init` binds `.z.*` in this order, each step wrapping whatever the step before it left:

1. `di.clienttracking` runs on **every** process: `.clients.clients` gets a row per inbound
   connection. Unless `clients.opencloseonly` is set, `.z.pg`, `.z.ps` and `.z.ws` are wrapped to
   count queries, errors and bytes. The only switch is the module's own `clients` section
   (`enabled`, `opencloseonly`, ...; see `di/clienttracking/clienttracking.md`).
2. Query logging, if on (above).
3. **zpsignore**: `.z.ps` is wrapped once more, outermost. An async message whose head is in the
   ignorelist runs with `value` and skips every wrapper beneath it. By default those heads are
   `` `upd ``, `` `.u.upd `` and their string forms, which covers the `` (`upd;t;x) `` stream into
   chainedtp, rdb and wdb. querylog already filters these heads itself, so in practice zpsignore
   keeps ticks out of client tracking. The check is `first` of the message, so a message sent as a
   string (`"upd[...]"`) is **not** skipped: its first element is a character.

```toml
[zpsignore]
enabled = true                   # default true
ignorelist = ["upd", ".u.upd"]   # default; each name matches its symbol and string head
```

Both run once per process; a second `di.torq.init` skips them. The builtin `tickerplant` and
`segmentedtp` settings set `clients` `opencloseonly` to true and `zpsignore` `enabled` to false,
so a tickerplant records connections only and its `.z.ps` stays unwrapped. An app `clients`
section **replaces the whole builtin section, not just the keys it sets**. An app that adds
`[clients]` to a tickerplant for any reason (to change `RETAIN`, say) must restate
`opencloseonly = true`, or the tickerplant's publish path goes back through client tracking.

### Log messages (logmsg)

As in TorQ (`.lg.publish`), every process publishes its warning and error log lines as the root
`logmsg` table, which the monitor subscribes to and shows on its web page. Each `log` dep function
logs, then offers the line to `publishlog`, which publishes a row once `.ps.initialised`:
`time sym proctype host loglevel id message`, with `sym` the procname, `id` the log context and
`loglevel` TorQ's `INF`, `WARN` or `ERR`. A publish that fails is dropped rather than logged, as
logging it would publish again; lines logged before pubsub is initialised are not published.

| setting | default | meaning |
|---|---|---|
| `logmsglevels` | `` `warn`error `` | levels published, any of `info`, `warn`, `error`; empty for none |

The four tickerplant types set `logmsglevels` empty, as TorQ's never loaded the code that publishes
`logmsg`. With levels set, `di.torq.init` creates the root `logmsg` table before `.ps.initialise`, so
it is published; without, there is no `logmsg` table.

### Report checks

Before app code loads, `di.torq.init` publishes `di.torq.checks` at root as `.checks.*` on every process, as
TorQ's `code/common/monitoringchecks.q` was, so a reporter query such as `.checks.memorycheck[2000000000]`
runs on the process it targets. App code can redefine any `.checks.*` function and its version wins. See
`di/torq/checks/checks.md`.

## Usage

```q
q)tq:use`di.torq
q)r:tq.init[`hdb;`hdb;()!()]
2026.07.09D12:48:40.352242000 INFO hdb mounting hdb from :/opt/torqx/app/hdb
2026.07.09D12:48:40.355727000 INFO hdb loaded tables: trade
q)r`proctype
`hdb
q)key r`config
`dir`connections`proctype`procname
q)key r`deps
`log`timer`handlers
q)tables[]
,`trade
```

Auto-detected identity, once the session is listening on the right port:

```q
q)system "p 5560"
q)r:tq.init[`;`;()!()]
2026.07.09D12:48:48.864626000 INFO hdb mounting hdb from :/opt/torqx/app/hdb
2026.07.09D12:48:48.864819000 INFO hdb loaded tables: trade
q)r`proctype
`hdb
q)r`procname
`hdb
```

The `overrides` dict recognizes four keys, all optional:

| key | effect |
|---|---|
| `log` | use this module instead of `di.util.log` for the `log` dependency |
| `timer` | use this module instead of `di.timer` for the `timer` dependency |
| `handlers` | use this module instead of `di.torq.handlers` for the `handlers` dependency |
| `norun` | if truthy, skip the `.{proctype}.run` post-init hook even if one exists |

### How the launcher fits in

In practice nothing calls `tq.init` directly like the examples above - that's what
`di/torq/bin/torqx_init.q` (a tiny QINIT-loaded script) does, parsing `-proctype`/`-procname`/
`-norun` off the command line and calling `init` with them, and what `di/torq/bin/torqx.sh`
does on top of that (start/stop/restart/status across a whole `process.csv`, without
duplicating any of the identity-resolution logic above - it only reads `process.csv`
to know *which* processes exist, never to resolve *who a given session is*, which
stays exclusively `di.torq`'s job). An optional `startwithall` column, as in TorQ, keeps a row with `0` out of
`torqx.sh start` / `start all`; it can still be started by name. An optional `extras` column, also as in
TorQ, adds q arguments to that row's process, e.g. `-parentproctype wdb`. It is read as shell words, as TorQ
evals its start line: quotes group words and `${VARS}` expand, e.g. `-schemafile ${TORQXAPPHOME}/database.q`.
An unquoted `${VAR}` holding a space splits into two words, so quote one that might: `"${TORQXAPPHOME}/x"`.
They come before any arguments given to `torqx.sh` itself, so don't give the same flag in both, and
`export-systemd` writes them into the unit.
`torqx.sh status` prints a table of each row's process, proctype, up/down, pid and port, as TorQ's
`torq.sh summary` does.

A port can be set from a base port, as in TorQ's `process.csv`: `{KDBBASEPORT}+20` adds 20 to the
`KDBBASEPORT` environment variable. `torqx.sh` accepts a number, `{VAR}`, `{VAR}+N` or `{VAR}-N`, and
refuses anything else, or a variable that isn't exported, before starting the process. Export the variable in
`setenv.sh`, since each process reads `process.csv` too, to find its own row and its connections.

An init error is logged with its stack trace and the process exits 3. To stop at the error instead, with a
`q))` prompt at the failing line, run the launcher as a script with `-stoponerror`:

```
q $TORQXHOME/di/torq/bin/torqx_init.q -proctype hdb -procname hdb1 -stoponerror
```

`-stoponerror` is a reserved flag, not a config override. It only takes effect when `torqx_init.q` is run as a
script. Under QINIT (the `torqx` alias and `torqx.sh`) it is ignored: the launcher prints a warning with the script
command above and keeps the trap (exit 3).

### Dev mode (tmux)

`torqx.sh start` normally launches each process as a background `nohup` process
redirecting to a logfile. The q binary is `$QCMD` from `setenv.sh`, or `q` when it is unset,
as in TorQ's `torq.sh`. Passing `--tmux` instead runs each process inside a
detached, **attachable tmux session** - one session per process, named
`<TORQXSTACKID>-<procname>` (e.g. `torqx-poc-rdb1`) - so a developer can attach to a
live `q)` console for any process:

```
torqx.sh start rdb1 --tmux      # or the alias:  torqx.sh devstart rdb1
torqx.sh attach rdb1            # attach to the q) console (or: tmux attach -t torqx-poc-rdb1)
torqx.sh status                 # tags tmux-managed procs with "(tmux)"
torqx.sh stop rdb1              # kills the process and cleans up its tmux session
```

`devstart`/`devstop`/`devattach` are aliases for `start --tmux`/`stop`/`attach`. The
tmux path keeps the *same* `-torqxstackid/-proctype/-procname` command-line signature as
the `nohup` path, so `stop`/`status` (which discover processes via `pgrep`) work
identically regardless of how a process was started. The pane keeps a crashed process
visible (`remain-on-exit`) and still tees output to the usual logfile (`pipe-pane`). It
re-sources `setenv.sh` inside the pane (via `bash -c`, **not** a login shell - a login
shell would source the user's profile and can inject a stale `QHOME`) so the process gets
the right environment even when a tmux server is already running, and it reproduces
torqx.sh's exact `QHOME`/`QLIC` in the pane (passed through if set, forced unset otherwise)
so q's licence resolution - including the common "infer `QHOME` from the q binary's
location" setup - matches the nohup path. Starting a process (either mode) first clears any
lingering tmux session for it, so a crashed `remain-on-exit` pane never coexists with a
freshly-started process. tmux mode is for local development; production stays on
`export-systemd`.

## Known gaps (v1)

- **Query logging (`[querylog]`) wraps `.z.*` by direct assignment.** If a phased event's `exec`
  is claimed after startup, logging for that event silently drops to zero with no error. See
  [Query logging](#query-logging-optional).
- `autodetect`'s host-matching has no `-procfile` override and no FinSpace-specific
  host handling - deliberately out of scope, same scoping-down `di.torq.servers` applies
  to its own `process.csv` reading.

## Testing

`test.csv`/`test.q` (k4unit) deliberately use the **real** `di.util.log`/`di.timer`/
`di.torq.handlers`/`di.torq.proc.hdb` rather than mocks - each of those is already covered by its own
module's tests, and `di.torq`'s actual job is wiring them together correctly, which
mocking them away wouldn't exercise. Only `TORQXAPPCONFIG`/`TORQXAPPHOME` are
repointed at a temp fixture (a scratch settings tree, `process.csv`, and a throwaway
custom proctype file that publishes its own `run` hook to assert on); the built-in
settings and registry are the checkout's own, found through `QPATH`, so the suite needs
no env vars set. Covers: `reqenv` erroring on a missing var, the framework home with and
without `TORQXHOME`, both auto-detect failure modes
(no match, ambiguous), explicit-identity init for both a built-in and a custom
proctype, config-cascade/deps reaching the started process type correctly, the
`.run` hook firing by default and being skipped when `norun` is set, and successful
auto-detection once the ambiguity is resolved. Run in a fresh q session (mutates
`system"p"` and `TORQXAPPCONFIG`/`TORQXAPPHOME`, don't interleave with other
modules' tests):

```q
q)k4unit:use`di.k4unit
q)k4unit.moduletest`di.torq
```
