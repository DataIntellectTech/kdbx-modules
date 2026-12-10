# di.kxdash

KX Dashboards queries through the gateway. A dashboard data source calls `.kxdash.dashexec`, which runs the query
on the gateway's backends and sends the result back in the message KX Dashboards expects. It is TorQ's
`code/gateway/kxdash.q` (`.kxdash`) as a KDB-X module, loaded by `di.torq.proc.gateway` when its `kxdash` setting is
on.

---

## Features

- A data source queries as in TorQ: `` .kxdash.dashexec["select from trade";`rdb`hdb;raze] ``, or parameterised:
  `` {[s] .kxdash.dashexec[({select from trade where sym in x};s);`rdb`hdb;raze]}[`MSFT] ``.
- Dashboards sends `(fn;f;w;r;(limit;query);user)`. A `.z.ps` `pre` hook catches it when `query` calls
  `.kxdash.dashexec`, keeps the ids `o` (`last value f`), `w`, `r` and `limit` for this handle, and passes `query`
  on as a string, so the exec owner (di.permissions, when on) checks and runs it.
- `.kxdash.dashexec` sends the query through the gateway's `asyncexecjpt` with the postback `` (`.kxdash.tag;ids) ``.
  A reply formatter turns the reply into `` (`.dash.rcv_msg;w;o;r;data) ``, with `data` cut to the row limit, or
  `` (`.dash.snd_err;w;r;error) `` for any error after dispatch (backend error, failed join, timeout, EOD reload,
  backend disconnect).
- Any other message in the dashboard format, such as the connection test, runs as sent, so the dashboard's own
  function replies.

---

## Dependencies

Injected (all required, passed to `init`):

| Key | Contract | The gateway passes |
|---|---|---|
| `log` | `` `info`warn`error ``, each `{[ctx;msg]}` | its `log` dep |
| `handlers` | `` `register`list `` of di.torq.handlers | its `handlers` dep |
| `asyncexecjpt` | `{[query;servertype;join;postback;timeout]}`: dispatch asynchronously and answer `.z.w` with `formatresponse[status;0b;postback,enlist[query],enlist result]` | its own `asyncexecjpt` |
| `setformatresponse` | `{[f]}`: install the reply formatter of that dispatcher | di.asyncdispatch's `setformatresponse` |

`use`d: none.

---

## Initialisation

Through the gateway, with `kxdash = true` in its settings. Under di.torq the gateway defers `init` until after
`initpermissions` and before the `.z.ps` wrappers (client tracking, query logging, zpsignore).

Standalone, with the four deps built by the caller:

```q
kx:use`di.kxdash; kx.init`log`handlers`asyncexecjpt`setformatresponse!(logdict;handlersdict;asyncexecjptfn;setformatresponsefn)
```

`init` installs the reply formatter, publishes the root entry points, registers an exec owner `kxdashdefault` on
`.z.ps` (running `value`, as KDB-X does) if `.z.ps` has none, and registers its `pre` hook `kxdash`.

---

## Exported Functions

### `init[deps]`
Validates `deps`, signalling `di.kxdash: ...` if any is missing or misshapen, then wires the hooks. A second `init`
registers nothing.

### `version`
The module version string.

---

## Root entry points

Root names, as Dashboards calls them by name:

- `.kxdash.dashexec[q;s;j]`: run query `q` on server types `s`, joined with `j`. It only runs from a dashboard
  query; a direct call signals.
- `.api.getFunctions`: Dashboards expects it. It returns `()`, and an existing one is kept.

The symbol `` `.kxdash.tag `` is reserved: an async reply whose postback starts with it is formatted for Dashboards.

---

## Permissions

The grants aren't made by default. With di.permissions on, a dashboard user needs `.kxdash.dashexec` (checked on
the query string), `.api.getFunctions`, whatever the backend query uses (checked by the gateway when it is
`permissioned`, and by the backends), and read on `.dash.u`: Dashboards' own function names that root variable, and
di.permissions checks every root variable a lambda names.

---

## Differences from TorQ

- A module loaded by the gateway's `kxdash` setting, not `.kxdash.enabled`; `dashps` and `dashparams` aren't
  published.
- A di.torq.handlers `pre` hook, where TorQ replaced `.z.ps` and ran each message twice. A message runs once, is
  permission-checked, and keeps the client tracking, query logging and zpsignore wrappers.
- Replies are built by a formatter installed through di.asyncdispatch's `setformatresponse`, with no `dashremote`
  and no `.gw.formatresponse` override, so backends run the user's query unchanged.
- Errors after dispatch are `.dash.snd_err`; TorQ sent plain strings for timeouts, EOD and disconnects.
- Only a query string that calls `.kxdash.dashexec` is caught; anything else runs as sent.

---

## Limits

- Errors before dispatch are plain strings, as in TorQ, such as the gateway's `permissioned` refusal.
- A server type with no backend gets no reply, as for `.gw.asyncexec`.
- di.kxdash owns the dispatcher's `formatresponse`: a later `setformatresponse` replaces it.
- With `kxdashdefault`, a later exec owner under another name is rejected by di.torq.handlers, and every async
  message, backend results included, goes through the handlers dispatcher. An async string assignment still lands
  at root (the gateway's tests check this).

---

## Using it with TorqX-POC

The POC runs the modules from the kdbx-modules checkout its `setenv.sh` points at (`TORQXHOME`), so gateway1
runs whatever di.kxdash that checkout holds.

**1. Turn it on.** Add `kxdash = true` on its own line in `appconfig/settings/gateway1.toml`, then restart gateway1:

```bash
source ./setenv.sh; torqx.sh stop gateway1; torqx.sh start gateway1
```

gateway1's log, `/tmp/torqx_<stackid>_gateway1.log`, should then show `KX Dashboards queries are on`. If Dashboards
reports `.kxdash.dashexec` as an error, kxdash isn't on: check that the setting was saved.

**2. Grant a dashboard user.** The POC has permissions on, and gateway1 is `permissioned`. Put the grants in
`appconfig/permissions/gateway.q`, which loads on the gateway only:

```q
pm:use`di.permissions;
pm[`grantfunction][`.kxdash.dashexec;`reader;{1b}];
pm[`grantfunction][`.api.getFunctions;`reader;{1b}];
pm[`grantaccess][`.dash.u;`readers;`read];
```

`trader` (password `traderpass`, role `reader`) can then use Dashboards. `torqx` is a superuser and needs no grants.
Without the `.dash.u` grant, `trader` is refused with `pm: no read permission on [.dash.u]`.
As a non-superuser, a bare `h"1+1"` is refused ("unsupported expression, superuser only"); that is di.permissions
working as designed. To check from q, use `h".api.getFunctions[]"`, which returns `()`.

**3. Connect Dashboards.** Add a kdb+/q connection to host `localhost`, port `5306`, with that user. Use kdb+/q
data sources, for example:

- today's prices from the rdb, for a line chart with X `time`, Y `price` and one series per `sym`:
  `` .kxdash.dashexec["select time,sym,price from trade";`rdb;raze] ``
- one-minute averages: `` .kxdash.dashexec["select price:avg price by sym,time:1 xbar time.minute from trade";`rdb;raze] ``
- across the rdb and hdb: `` .kxdash.dashexec["select from trade";`rdb`hdb;raze] ``
- the syms to choose from: `` .kxdash.dashexec["distinct exec sym from trade";`rdb;raze] ``

Results are cut to the data source's Max rows. With Polling, each poll re-runs the query through the gateway.

**4. Take a sym from a view state.** Write the data source as a lambda; Dashboards lists its parameter, which you
bind to a view state of type Symbol (`vsSym`, say). The value must reach the backend as data, as a
`(function;argument)` pair, not inside the query string, where the backend would read `X` as an undefined name:

- a data grid summarising the last hour per sym, where `sym in s` takes one sym or a multi-select list:
  `` {[X] .kxdash.dashexec[({[s] 0!select last price,high:max price,low:min price,vwap:size wavg price,volume:sum size,trades:count i by sym from trade where sym in s,time>.z.p-0D01:00};X);`rdb;raze]} ``
- one sym's prices over the last hour: `` {[X] .kxdash.dashexec[({[s] select time,price from trade where sym=s,time>.z.p-0D01:00};X);`rdb;raze]} ``

Put `sym` first in the `where`: it has the `g#` attribute. A String view state needs `` s:$[10h=abs type s;`$s;s]; ``
at the start of the inner function. With Auto-execute on, the component re-queries when the view state changes.

**If startup hangs,** a process failed its init: look at the end of its log. Don't list di.kxdash in the
gateway's `deps.toml` (see gateway.md's Dependencies).

---

## Running Tests

From the repo root, with the repo on `QPATH`:

```q
q)k4unit:use`di.k4unit
q)k4unit.moduletest`di.kxdash
```

The suite uses mocks only, with no sockets or files. The gateway's suite runs real dashboard queries through its
fixture gateway, where `kxdash` is on.
