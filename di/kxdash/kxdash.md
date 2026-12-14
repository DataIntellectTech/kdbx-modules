# di.kxdash

Lets KX Dashboards query a gateway. A dashboard data source calls `.kxdash.dashexec`, which runs the query on the
gateway's backends and sends the result back in the message KX Dashboards expects. Extracted from TorQ's
`code/gateway/kxdash.q` (`.kxdash`), and loaded by `di.torq.proc.gateway` when its `kxdash` setting is on.

---

## Features

- Query from a dashboard data source as in TorQ: `` .kxdash.dashexec["select from trade";`rdb`hdb;raze] ``
- Pass dashboard values to the backend as data, in a `(function;argument)` pair, for view-state driven components
- Reply with `` (`.dash.rcv_msg;w;o;r;data) ``, with `data` cut to the data source's row limit, or with
  `` (`.dash.snd_err;w;r;error) `` for any error after dispatch: backend error, failed join, timeout, EOD reload or
  backend disconnect
- Catch only dashboard queries that call `.kxdash.dashexec`: anything else in the dashboard format, such as the
  connection test, runs as sent
- Run each message once, through the di.torq.handlers `.z.ps` chain, so di.permissions checks it and the client
  tracking, query logging and zpsignore wrappers still see it
- Inject every dependency: no config and no hard module dependencies

---

## Dependencies

| Dependency | Key | Required | Description |
|---|---|---|---|
| logger | `` `log `` | yes | `info`, `warn`, `error`, each binary `{[c;m]}`. Only `info` is called |
| handlers | `` `handlers `` | yes | di.torq.handlers' `register` and `list`, to add the `.z.ps` hook |
| dispatcher | `` `asyncexecjpt `` | yes | `{[query;servertype;join;postback;timeout]}`: dispatches asynchronously and answers `.z.w` with `formatresponse[status;0b;postback,enlist[query],enlist result]`. The gateway passes its own `asyncexecjpt` |
| reply formatter | `` `setformatresponse `` | yes | `{[f]}`: installs the dispatcher's reply formatter. The gateway passes di.asyncdispatch's `setformatresponse` |

**Hard dependency:** none. The module `use`s no other modules, so it has no `deps.toml`.

`init` signals `di.kxdash: ...` at once if `deps` isn't a dict, if a key is missing, or if a value has the wrong
shape. There is no default for any of them.

---

## Initialisation

`init[deps]` takes the one dictionary of dependencies above. There are no configuration keys.

Through the gateway, set `kxdash = true` in its settings. Under di.torq the gateway defers `init` through
`.proc.addinitlist`. It then runs after `initpermissions`, so di.permissions owns `.z.ps` first, and before the
`.z.ps` wrappers (client tracking, query logging, zpsignore), so the hook sits inside them.

Standalone, with the dependencies built by the caller:

```q
kx:use`di.kxdash
deps:`log`handlers`asyncexecjpt`setformatresponse!(logdict;handlersdict;asyncexecjptfn;setformatresponsefn)
kx.init deps
```

`init` then:

1. installs the reply formatter;
2. publishes the root entry points;
3. registers an exec owner `kxdashdefault` on `.z.ps`, running `value` as KDB-X does, if `.z.ps` has none;
4. registers its `pre` hook `kxdash`.

---

## Exported Functions

### `init[deps]`
Validates `deps`, then wires the hooks and logs `KX Dashboards queries are on: .kxdash.dashexec published` at
`info`. A second `init` registers nothing.

### `version`
The module version string, read from the `VERSION` file.
```q
kx.version
/ "0.1.0"
```

---

## Root entry points

Dashboards calls these by name, so they are published at root:

| Name | Description |
|---|---|
| `.kxdash.dashexec[q;s;j]` | Runs query `q` on server types `s`, joined with `j`, and replies to the dashboard. It only runs from a dashboard query; a direct call signals `di.kxdash: dashexec only runs from a dashboard query` |
| `.api.getFunctions[]` | Dashboards expects it on the process. Returns `()`; an existing definition is kept |

The symbol `` `.kxdash.tag `` is reserved: an async reply whose postback starts with it is formatted for Dashboards.

**How a query flows.**

1. Dashboards sends `(fn;f;w;r;(limit;query);user)`.
2. The `pre` hook keeps the ids `o` (`last value f`), `w` and `r` and the row limit, and passes `query` on, so the
   exec owner (di.permissions, when on) checks and runs it.
3. `.kxdash.dashexec` dispatches through `asyncexecjpt` with the postback `` (`.kxdash.tag;ids) ``.
4. The reply formatter turns the tagged reply into `.dash.rcv_msg` or `.dash.snd_err`.

---

## Permissions

No grants are made by default. With di.permissions on, a dashboard user needs:

- `.kxdash.dashexec`, checked on the query string;
- `.api.getFunctions`;
- read on `.dash.u`, because Dashboards' own function names that root variable, and di.permissions checks every
  root variable a lambda names;
- whatever the backend query uses. The gateway checks it when it is `permissioned`, and the backends check it too.

---

## Setup Guide: TorqX-POC

TorqX-POC runs the modules from the kdbx-modules checkout that its `setenv.sh` points at (`TORQXHOME`). gateway1
therefore runs whatever di.kxdash that checkout holds.

### 1. Turn it on

Add this to `appconfig/settings/gateway1.toml`, on its own line:

```toml
kxdash = true    # load di.kxdash so KX Dashboards can query the gateway
```

### 2. Grant a dashboard user

The POC has permissions on, and gateway1 is `permissioned`. Put the grants in `appconfig/permissions/gateway.q`. A
rules file named after the proctype loads on the gateway only, after `default.q`:

```q
/ KX Dashboards through gateway1: the entry points a dashboard user calls
pm:use`di.permissions;
pm[`grantfunction][`.kxdash.dashexec;`reader;{1b}];
pm[`grantfunction][`.api.getFunctions;`reader;{1b}];
/ KX Dashboards' own function reads its root variable .dash.u
pm[`grantaccess][`.dash.u;`readers;`read];
```

End the file with a newline. Otherwise anything appended later runs on to the last line and breaks gateway1's
startup.

`trader` (password `traderpass`, role `reader`) can then use Dashboards. `torqx` is a superuser and needs no grants.

### 3. Start or restart gateway1

```bash
cd TorqX-POC && source ./setenv.sh
torqx.sh stop gateway1; torqx.sh start gateway1
```

Check that it wired up:

```bash
grep -E "KX Dashboards|kxdash|FAILED" /tmp/torqx_<stackid>_gateway1.log
```

You should see `KX Dashboards queries are on: .kxdash.dashexec published` and
`registered pre handler kxdash on .z.ps`, and no failure lines. Then check from q, before Dashboards is involved:

```q
h:hopen`::5306:trader:traderpass
h".api.getFunctions[]"    / () - kxdash is on and the grants are loaded
```

### 4. Connect Dashboards

1. Start Dashboards and open its editor in the browser.
2. Add a kdb+/q connection: host `localhost`, port `5306`, with that user.
3. Press the connection's test button. It sends `1+1`, which kxdash passes straight through.
4. Add a component, such as a Data Grid, whose data source is a kdb+/q query on that connection:
   `` .kxdash.dashexec["select from trade";`rdb`hdb;raze] ``

Results are cut to the data source's Max rows. Switch the data source from Static to Polling to keep it live: each
poll re-runs the query through the gateway.

### 5. Example queries

| Use | Data source |
|---|---|
| everything, across the rdb and hdb | `` .kxdash.dashexec["select from trade";`rdb`hdb;raze] `` |
| a count summed across backends | `` .kxdash.dashexec["count trade";`rdb`hdb;{sum x}] `` |
| today's prices, for a Line chart with X `time`, Y `price`, grouped by `sym` | `` .kxdash.dashexec["select time,sym,price from trade";`rdb;raze] `` |
| one-minute averages, for fewer points | `` .kxdash.dashexec["select price:avg price by sym,time:1 xbar time.minute from trade";`rdb;raze] `` |
| the syms to choose from, for a dropdown | `` .kxdash.dashexec["distinct exec sym from trade";`rdb;raze] `` |
| a deliberate error, shown as a Dashboards error | `` .kxdash.dashexec["select from nosuch";`rdb;raze] `` |

### 6. Take a sym from a view state

1. Create a view state of type Symbol, `vsSym`, say, with a default sym from your data.
2. Write the data source as a lambda. Dashboards lists its parameter `X`; bind it to `vsSym`.
3. Add a dropdown or text input that writes to `vsSym`. With Auto-execute on, the component re-queries when it
   changes.

The value must reach the backend as data, in a `(function;argument)` pair. Inside the query string, the backend
would read `X` as an undefined name.

A data grid summarising the last hour per sym. `sym in s` takes one sym or a multi-select list:

```q
{[X] .kxdash.dashexec[({[s] 0!select last price,high:max price,low:min price,vwap:size wavg price,
  volume:sum size,trades:count i by sym from trade where sym in s,time>.z.p-0D01:00};X);`rdb;raze]}
```

One sym's prices over the last hour:

```q
{[X] .kxdash.dashexec[({[s] select time,price from trade where sym=s,time>.z.p-0D01:00};X);`rdb;raze]}
```

Paste each data source into Dashboards as one line. Put `sym` first in the `where` clause, since it has the `g#`
attribute. For a String view state, start the inner function with `` s:$[10h=abs type s;`$s;s]; ``.

### Troubleshooting

| Symptom | Cause and fix |
|---|---|
| Dashboards shows `.kxdash.dashexec` as an error | kxdash isn't on. Check that `kxdash = true` is saved in `gateway1.toml`, then restart gateway1 |
| `pm: no read permission on [.dash.u]` | The `.dash.u` grant is missing (step 2). Another `no read permission on [<name>]` is fixed the same way, with `grantaccess` on that name |
| `h"1+1"` refused with `unsupported expression, superuser only` | Expected for a non-superuser. Check with `h".api.getFunctions[]"` instead |
| The stack hangs on startup | A process failed its init: look at the end of its log. Don't list di.kxdash in the gateway's `deps.toml` (see gateway.md's Dependencies) |
| No reply at all | A server type with no connected backend gets no reply. Check the backend is up and the server type is spelled right |
| Dashboards on Windows, the stack in WSL | `localhost:5306` normally forwards. If it doesn't, use the WSL IP from `hostname -I` |

---

## Running Tests

Start q with `QPATH` set to the `kdbx-modules` directory, otherwise `use` fails with `'notfound`:

```bash
cd kdbx-modules && QPATH=$PWD q
```

```q
k4unit:use`di.k4unit
k4unit.moduletest`di.kxdash
```

Run the tests in a fresh q session: `use` loads a module once per process, so a module already initialised there
registers nothing again.

The suite uses mocks only, with no sockets or files. It covers:

- dependency validation;
- wiring with and without an existing exec owner, and a second `init`;
- the `pre` hook on dashboard, connection-test and other messages;
- `dashexec`'s dispatch and its refusal outside a dashboard query;
- the reply formatter's `rcv_msg`, row limit, `snd_err` and pass-through cases.

The gateway's suite runs real dashboard queries through its fixture gateway, where `kxdash` is on.

---

## Notes

**Differences from TorQ:**

- Loaded by the gateway's `kxdash` setting, not `.kxdash.enabled`. `dashps` and `dashparams` aren't published.
- A di.torq.handlers `pre` hook, where TorQ replaced `.z.ps` and ran each message twice. A message runs once, is
  permission-checked, and keeps the client tracking, query logging and zpsignore wrappers.
- Replies are built by a formatter installed through di.asyncdispatch's `setformatresponse`, with no `dashremote`
  and no `.gw.formatresponse` override, so backends run the user's query unchanged.
- Errors after dispatch are `.dash.snd_err`. TorQ sent plain strings for timeouts, EOD and disconnects.
- Only a query that calls `.kxdash.dashexec` is caught; anything else runs as sent.

**Limits:**

- Errors before dispatch, such as the gateway's `permissioned` refusal, are plain strings, as in TorQ.
- A server type with no backend gets no reply, as for `.gw.asyncexec`.
- Dashboard queries have no timeout (`0Wn`), as in TorQ.
- di.kxdash owns the dispatcher's `formatresponse`: a later `setformatresponse` replaces it.
- With `kxdashdefault`, di.torq.handlers rejects a later exec owner under another name. Every async message,
  backend results included, then goes through the handlers dispatcher. An async string assignment still lands at
  root (the gateway's tests check this).
