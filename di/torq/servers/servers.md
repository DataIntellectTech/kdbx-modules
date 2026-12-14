# di.torq.servers

TorQ's `.servers` (`code/handlers/trackservers.q`) as a kdb-x module. The parts the discovery
protocol uses are ported line for line and published at root names (`.servers.*`,
`.dotz.liveh*`); the registry and settings are root `.servers.*` globals. No access-list files,
no FinSpace. `log`, `timer` and `handlers` are injected (all required).

## init and config

`init[deps]` takes the injectables and this process's config in one dict (di.torq merges them).
It sets the `.servers.*` globals, publishes the root names, and registers a `.z.pc`
observer (via `handlers`) and the `discoveryretry`/`serversretry` timer jobs (via `timer`). A
second call refreshes everything but registers nothing twice. It opens no connections.

`deps` keys:

| key | kind | meaning |
|---|---|---|
| `log` | injectable | binary `` `info`warn`error `` `{[c;m]}` logger dict |
| `timer` | injectable | di.timer contract; `addjob` = the 6-arg `custom` form `{[id;func;params;period;mode;opts]}` |
| `handlers` | injectable | di.torq.handlers contract; `register[event;phase;nm;pri;func]` |
| `proctype`/`procname` | config | this process's own identity (required); returned by `.servers.getdetails` |
| `processcsv` | config | **path** to `process.csv`; supplied by di.torq (legacy `.proc.file`) |
| `nontorqprocessfile` | config | path to the non-TorQ process file (legacy `NONTORQPROCESSFILE`); default `nontorqprocess.csv` in `processcsv`'s directory |

The settings are flat config keys, each setting its `.servers.*` global. `di/torq/settings/default.q`
supplies every process's values; `discoveryregister`, `connectionsfromdiscovery` and `debug` are
`0b` there, so discovery is off unless the app turns it on. `di/torq/settings/discovery.q`
supplies the discovery process's values.

| key | global | trackservers.q default |
|---|---|---|
| `enabled` | `.servers.enabled` | `1b` — gates the `discoveryretry`/`serversretry` timer jobs |
| `connections` | `.servers.CONNECTIONS` | `` ` `` |
| `discoveryregister` | `.servers.DISCOVERYREGISTER` | `1b` |
| `connectionsfromdiscovery` | `.servers.CONNECTIONSFROMDISCOVERY` | `1b` |
| `subscribetodiscovery` | `.servers.SUBSCRIBETODISCOVERY` | `1b` |
| `discoveryretry` | `.servers.DISCOVERYRETRY` | `0D00:05`; string or seconds allowed |
| `tracknontorqprocess` | `.servers.TRACKNONTORQPROCESS` | `0b` |
| `hopentimeout` | `.servers.HOPENTIMEOUT` | `2000` |
| `retry` | `.servers.RETRY` | `0D00:05`; string or seconds allowed |
| `retain` | `.servers.RETAIN` | `` `long$0D00:30 `` |
| `autoclean` | `.servers.AUTOCLEAN` | `0b` |
| `debug` | `.servers.DEBUG` | `1b` |
| `startup` | `.servers.STARTUP` | `0b` — when set, di.torq runs `.servers.startup` after the process module loads (legacy torq.q l.673); `di/torq/settings/hdb.q` sets it, as legacy's hdb.q does |
| `discovery` | `.servers.DISCOVERY` | `` enlist` `` |
| `userpass` | `.servers.USERPASS` | `` ` `` — `user:pass` attached to every **outbound** connection. `di.torq` resolves it from a password file if the setting is absent (see below) |
| `passwords` | `.servers.PASSWORDS` | empty dict — per-target override keyed on hpup, e.g. `` `:host:1234!`user:pass ``. Wins over `userpass` |
| `sockettype` | `.servers.SOCKETTYPE` | empty dict — proctype to `tcp`, `tcps` or `unix` for connections to it; see "Socket types" |

```q
svc:use`di.torq.servers
svc.init[deps]           / deps = injectables + config, assembled by di.torq
svc.startup[config]      / config`connections / config`processcsv as legacy CONNECTIONS / .proc.file
h:svc.gethandlebytype[`hdb;`any]
h "1+1"
```

## Exported functions

| Function | Signature | Description |
|---|---|---|
| `init` | `init[deps]` | Wire deps + config, record identity, publish root names, install the `.z.pc` handler + timer jobs. Idempotent. |
| `startup` | `startup[config]` | Legacy `startup` (l.323–345). `config`connections`/`config`processcsv` stand in for `.servers.CONNECTIONS`/`.proc.file`. |
| `getservers` | `getservers[proctype]` | Live (`w` non-null) `SERVERS` rows for a proctype. |
| `gethandlebytype` | `gethandlebytype[proctype;selection]` | One live handle via `` `any``/`roundrobin`/`last``; `0Ni` if none. Bumps usage stats. |
| `waitfortype` | `waitfortype[proctype;timeoutms;pollms]` | Poll `startup` then `retry` every `pollms` until a live connection exists (`1b`) or `timeoutms` passes (`0b`). |
| `readprocesscsv` | `readprocesscsv[path]` | Read `process.csv` as `host`, `port`, `proctype`, `procname`. A port may be an expression, as in TorQ: `{VAR}` expands from the environment and the result is evaluated, e.g. `{KDBBASEPORT}+20`. A port that doesn't evaluate to a single integer, or uses an unset variable, is null. di.torq uses it to find its own row. |
| `getapimeta` | `getapimeta[]` | This module's api metadata, one row per **callable** API function (`init`/`getapimeta` plumbing omitted), for `di.torq` to register with `di.api`. |

## The `SERVERS` table

Legacy's `.servers.SERVERS` (l.10), at that root name:

```q
.servers.SERVERS:([]procname:`symbol$();proctype:`symbol$();hpup:`symbol$();w:`int$();hits:`int$();startp:`timestamp$();lastp:`timestamp$();endp:`timestamp$();attributes:())
```

`w` is the live handle (`0Ni` when disconnected), `hits`/`lastp` drive handle selection,
`startp`/`endp` track lifecycle, `attributes` is the process's `.proc.getattributes[]` dict.
`.servers.procstab` and `.servers.nontorqprocesstab` (l.325–326) are set by `startup`.

## Discovery protocol (ported from trackservers.q)

Published at root by `init`, same bodies as legacy:

| Name | trackservers.q |
|---|---|
| `.dotz.liveh` / `.dotz.livehn` / `.dotz.liveh0` | dotz.q l.8 |
| `.servers.opencon` | l.50–59, plus `withcreds` for the password append |
| `.servers.cleanup` | l.116–118 |
| `.servers.addnthawc` | l.121–128 |
| `.servers.getdetails` | l.137 |
| `.servers.addh` | l.130–134 |
| `.servers.addhw` / `.servers.addw` | l.139–150 |
| `.servers.retry` | l.157 |
| `.servers.retrydiscovery` | l.158–168 |
| `.servers.autodiscovery` | l.171 |
| `.servers.retryrows` | l.174–185 |
| `.servers.removerows` | l.201–204 |
| `.servers.register` | l.207–211 |
| `.servers.querydiscovery` | l.215–221 |
| `.servers.registerfromdiscovery` | l.225–231 |
| `.servers.addprocs` | l.233–244 (calls `.servers.addprocscustom`) |
| `.servers.procupdate` | l.251 |
| `.servers.refreshattributes` | l.255–258 |
| `.servers.getserverbytype` / `.servers.gethandlebytype` / `.servers.gethpbytype` | l.97–107, over `SERVERS` |
| `.servers.domainsocketsenabled` | l.261–267 |
| `.servers.formathp` | l.271–307 |
| `.servers.formatprocs` | l.310–314 |
| `.servers.startup` | l.323–345 |
| `.servers.pc` | l.383, run on `.z.pc` |
| timers `discoveryretry` / `serversretry` | l.387–389 |

Also defined at root, for di.subscriptions' `.sub` and the tickerplants' startup waits:
- `.servers.getservers` (5-arg; the exported 1-arg `getservers` is separate);
- `.servers.connectcustom` (called by `retryrows`) and `.servers.addprocscustom` (called by `addprocs`), each kept if
  already defined, as legacy;
- `.servers.startupdepnamecycles`, `.servers.startupdepcycles` and `.servers.startupdependent`.

The root `.servers.gethandlebytype` is legacy's `getserverbytype[;`w;]`: it reopens dead handles first
(`getservers[…;1b;1b]`). The exported `gethandlebytype` does not; it picks only from live rows.

`.servers.getserverbytype`/`.servers.gethpbytype` share their names with di.serverselect's
`getserverbytype`/`gethpbytype`, but read a different registry: these pick from `.servers.SERVERS` (this
process's connections, by proctype), di.serverselect's from its own server pool (filled by `addserver*`).

They are built on the module-private `attributematch`, `reqprocsnotconn`, `reqproctypesnotconn`,
`reqprocnamesnotconn` and `startupdepcyclestypename`.

The discovery process (`di.torq.proc.discovery`) calls `addw`, `removerows`, `cleanup`,
`startup`, reads `SERVERS`/`nontorqprocesstab`, and pushes `procupdate`/`autodiscovery` to
peers. Peers call discovery's root `register` (as `` `..register ``) and `getservices`.

**Conversions** (legacy calls with no di equivalent):
- `.lg.*` becomes the injected `log`.
- `.dotz.set` on `.z.pc` becomes `handlers[`register]`.
- `.timer.repeat` becomes `timer[`addjob]`, mode 3 (next run from finish), period as a timespan.
- `.proc.cp[]` becomes `.z.p`.
- `.proc.procname`/`proctype` in `getdetails` become init's identity.
- `.proc.readprocs` becomes `readprocesscsv`; it resolves `{VAR}` in the port column only, not in host, proctype or procname.
- `.proc.getconfigfile` becomes `nontorqprocessfile`.
- In `startupdepcyclestypename`, `.servers.startup[]` becomes `.servers.startup ()!()` (the stored
  globals), `.proc.procname` becomes init's identity, and `.os.sleep` becomes `system "sleep "`.
- In `querydiscovery`, the 5-arg `getservers[`proctype;`discovery;()!();0b;0b]` becomes its result:
  live discovery rows.

**Not ported** (discovery does not reach them):
- `loadpassword`/`LOADPASSWORD` — the credential **file read** lives in `di.torq` instead, so the
  module reads no files (`USERPASS`/`PASSWORDS` themselves are ported — see "Outbound credentials");
- FinSpace's `finspace` socket type (so `retryrows` dials `hpup`);
- `names`/`types`/`unregistered`/`checkw`/`reset`.

**Residual:** `.servers.startup` is config-driven (`startup[config]`), so legacy's `.servers.startup[]` throws
`'type`. Accepting an empty call would silently connect to nothing; no port code calls it that way.

**Legacy behaviour that differs from di.torq.servers 0.3.0:**
- This process's own row (its proctype and procname) is never registered, from process.csv or
  discovery, so it is never dialled. Legacy, and 0.4.0 to 0.8.0, dialled it and timed out (from 0.8.1).
- `retry` skips discovery rows and no longer sweeps first (`cleanup` runs from `.z.pc` and
  `addnthawc`).
- The retry job runs every `RETRY` (5m), not 10s.
- `localhost` hpups resolve to `.z.h`.
- With `connectionsfromdiscovery` on (off by default), `startup` dials only discovery rows and
  learns the rest from it.

## Tests

`test.q` + `test.csv` (97 checks) spawn real q peers. They cover:
- init validation, wiring and idempotency;
- `startup` against a live and a dead peer (discovery off);
- `gethandlebytype`, and retry recovering an ungraceful kill;
- `.servers.gethpbytype` (live, dead and unknown-selection) and the root `.servers.gethandlebytype`, `.servers.addh`, the `.servers.addprocscustom` hook called by `addprocs`, and `.servers.refreshattributes`
  re-registering with a live discovery stub;
- `waitfortype`, including a discovery stub that comes up after `startup`;
- `attributematch`, the root 5-arg `.servers.getservers`, `.servers.startupdepnamecycles`,
  `.servers.startupdepcycles` and `.servers.startupdependent`;
- input validation and `getapimeta`;
- socket types: the setting, the hpup for each type, the remote-host fallback, credentials on a
  unix target, a real connection over a Unix socket, and `addw` keeping `:host:port`.

The rest of the discovery protocol is covered by `di.torq.proc.discovery`'s suite. Run in a fresh
q session with `QHOME` set to a q install whose `bin/q` can be launched:

```q
k4unit:use`di.k4unit
k4unit.moduletest`di.torq.servers
```

---

## Outbound credentials

`opencon` attaches `user:pass` to the connection string before dialling, as TorQ's does:

```q
withcreds:{[hpup]
  s:string hpup;
  tcps:s like ":tcps:*";
  up:.servers.USERPASS^.servers.PASSWORDS hpup;
  $[null up;hpup;(2+tcps)>=sum ":"=s;`$s,":",string up;hpup]
  };
```

- a per-target `PASSWORDS` entry wins over `USERPASS`;
- a hpup that **already** carries credentials is left alone — that is what the colon count tests
  (`:host:port` has two, `:tcps://host:port` three);
- with neither set, the string is unchanged and the connection is anonymous, which is the
  behaviour every release before this one had.

**Why it matters.** A process that permissions its own message handlers (`di.permissions`) refuses
an unauthenticated peer, so without credentials an otherwise healthy stack cannot connect to
itself — the rdb cannot reach the tickerplant, the gateway cannot reach its backends, and
discovery collapses. Connection management and access control have to agree on this, which is why
the setting lives here rather than in `di.permissions`.

**Where the credentials come from.** The module reads no files. `di.torq` resolves `userpass` from
`$TORQXAPPCONFIG/passwords/{default|<parentproctype>|<proctype>|<procname>}.txt` — one line, `user:pass`, most
specific file wins — and passes it in config, unless the settings cascade already named it. That
mirrors TorQ's hierarchic `loadpassword`.

The file is **plaintext on disk**, as TorQ's is, and TorQ's own comment says what to do about it:
*"If required, change this method to something more secure!"* The credentialed connection string is
never logged.

---

## Socket types

`sockettype` sets how this process connects to each proctype, as TorQ's `.servers.SOCKETTYPE` does:

```toml
[sockettype]
rdb = "unix"
hdb = "tcps"
```

In a `.q` settings file: ``sockettype:`rdb`hdb!`unix`tcps``.

| type | hpup | needs |
|---|---|---|
| `tcp` | `:host:port` | nothing; the default for a proctype not listed |
| `unix` | `:unix://port` | the target on the same host; otherwise `formathp` warns and uses tcp |
| `tcps` | `:tcps://host:port` | TLS on the target (below) |

- `formatprocs` applies it to the target's proctype, for rows from `process.csv`, the non-TorQ
  process file and discovery.
- An unknown type stops init: `setting sockettype: unknown socket type: udp`.
- A later settings tier's `[sockettype]` replaces the whole section; entries are not merged.
- Credentials are appended as for tcp: `:unix://5304:user:pass`. A `passwords` entry must be keyed on
  the address for the socket type in use, e.g. `` `:unix://5304!`user:pass `` or
  `` `:tcps://host:5304!`user:pass ``. An entry keyed on `:host:5304` no longer matches once that proctype
  is set to `unix` or `tcps`.

**Two differences from TorQ**, so that discovery only hands out `:host:port`, which each client then
formats with its own `sockettype`:
- `addhw` (behind `addw`) records `:host:port` whatever `sockettype` says. `addprocs` splits a served
  hpup on `:` to get host and port back, and `:unix://5304` would give host `unix` and no port.
- `di.torq.proc.discovery` clears `sockettype` at init, so the rows it records from `process.csv`
  are `:host:port` too. With a shared `[sockettype]` section, TorQ's discovery serves
  `:tcps://host:port` and `:unix://port`, and its clients dial `:tcps:////host:port` and `:unix::`.

**TLS.** The target needs q's `-E 1` (TLS and plain) and its certificate in the environment:

```bash
export SSL_CERT_FILE=/path/server.pem SSL_KEY_FILE=/path/server.key
```

Put `-E 1` in the target's `extras` column of `process.csv`. Each process that connects over `tcps`
needs the CA that signed the certificate:

```bash
export SSL_CA_CERT_FILE=/path/ca.pem
```

Don't use `-E 2` (TLS only) on a TorqX process: it refuses plain TCP, and discovery always connects
over plain TCP.
