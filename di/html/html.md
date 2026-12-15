# di.html

Websocket pub/sub, JSON formatting and page serving for browser front ends: a q process serves a page
from a directory, the page opens a websocket back to it, calls named functions and receives table
updates. A port of TorQ's `code/common/html.q`, which TorQ's monitor web page used. The monitor
(`di.torq.proc.monitor`) is the only user.

## Dependencies

- Injected: `log`, `handlers`. `init` errors if either is missing.
- No `use`d modules.

## init[config;deps]

| config key | meaning |
|---|---|
| `home` | optional; the page directory, set as `.h.HOME` so the built-in HTTP handler serves its files |

`init` sets `.h.tx`/`.h.ty` for the `non` format (a string sent as html), as TorQ did, so a page is
opened at `http://host:port/.non?f[]` for a root function `f` that returns it. It records this process's
host name for `readpagereplaceHP`, and registers through `handlers`:

| event | phase | handler |
|---|---|---|
| `.z.ws` | `exec` | decode the request, call the allowed function, reply with the result |
| `.z.wc`, `.z.pc` | observer | remove the closed handle from every table's subscribers |

A second `init` updates `.h.HOME` and the log, and registers nothing again. If another module already
owns `.z.ws` (`di.permissions` refuses websockets), `init` logs a warning and registers nothing, so
pages load but cannot connect.

## Requests and replies

A page sends a serialised JSON object, `{"func":"start"}` or `{"func":"bucketlmchart","arg":5}`, and
gets back a serialised JSON object `{"name":...,"data":...}`; TorQ's `kdbconnect.js` and `c.js` handle both
ends. `func` must have been named with `allow`; the other values are the arguments, in order. A missing
`func` or a name not allowed is logged at error and signalled.

Published rows arrive as `{"name":"upd","data":{"tablename":t,"tabledata":rows}}`.

## Exports

| function | description |
|---|---|
| `init[config;deps]` | see above |
| `addtables[tables]` | register tables for pub/sub; can be called more than once |
| `pub[table;rows]` | send rows to the table's subscribers; nothing for no rows |
| `sub[table;syms]` | subscribe the caller (`` ` `` for every table); returns the name and a keyed table's rows or an unkeyed table's empty schema, or `()` for a registered name that is no root table |
| `wssub[table]` | `sub[table;`]`, returning nothing; what a page's start function calls |
| `allow[name;function]` | let a page call `function` as `name` |
| `dataformat[name;tables]` | a reply named `name` with each table JSON-formatted |
| `readpagereplaceHP[file]` | the file under `.h.HOME` as a string, with `MYKDBSERVER` and `MYKDBPORT` replaced by this process's host (quoted) and port |
| `version` | module version |

JSON formatting converts timestamps and datetimes to ISO 8601 strings (to the second), dates and months to
milliseconds since 1970, and times, minutes and seconds to milliseconds since midnight. Other columns
are unchanged.

## Differences from TorQ

- A page can only call functions named with `allow`. TorQ's `.html.evaluate` called `value` on the
  name it was sent, so anyone who could open a websocket could run any code.
- Handlers are registered through `di.torq.handlers`; TorQ set `.z.ws` and wrapped `.z.wc` and `.z.pc`.
- `.h.HOME` comes from `init`'s `home`, not the `KDBHTML` environment variable.
- The host for `readpagereplaceHP` is looked up at `init`. TorQ's monitor read its page once at load.
- Dates are converted to milliseconds without the datetime type.
- `sub` to a registered name that is not a root table returns `()`. TorQ's monitor subscribes pages to
  `lmchart`, a function, and TorQ's `sub` signals `'type` for it on KDB-X, after adding the subscriber.
- Not ported: `end` (sends `.u.end` to every subscriber; nothing called it).

## Example

```q
html:use`di.html
html.init[enlist[`home]!enlist "/path/to/page";`log`handlers#deps]
html.addtables`trade
html.allow[`start;{[x] html.wssub`trade; html.dataformat["start";enlist[`trade]!enlist -10#trade]}]
pagehtml:{[x] html.readpagereplaceHP "index.html"}
/ browse to http://host:port/.non?pagehtml[]
html.pub[`trade;newrows]
```
