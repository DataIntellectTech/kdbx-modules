# di.anycache

The AnyCache getter. Any process loads it to read the newest static cache build into memory, or to write a
cache request for the setter to build. The setter, which builds the caches and serves them over IPC, is the
module `di.torq.proc.setter`; see `di/torq/proc/setter/setter.md` for the modes, limits and disk layout.

Ported from `TorQ/code/common/getter.q`.

## Dependencies

- Injected: `log`, a dict with `info`, `warn` and `error` functions, as `di.util.log`'s `logdict` holds under
  `` `log ``. `init` errors if it is missing or lacks a function, as in the other modules. TorQ's getter logged
  nothing and this one logs nothing, so the functions are stored and not called.
- Loaded with `use`: `di.util.cfg`, to resolve `cacherootdir`.
- Root: writes `.anycache.cache.<component>`, one variable per component cache, for `loadcaches`.

## Config

`init` reads one key of its config dict, `anycache`: the same dict, with the same four keys, that the setter
reads. Give a process that uses the getter the same setting as the setter, and make sure it sees the same
`cacherootdir` on disk. `setter.md` has the format and an example:

| key | meaning |
|---|---|
| `cachename` | name of the cache; static builds live under `<cacherootdir>/<cachename>` |
| `asyncprocessname` | prefix of the folders `requestnewcache` writes |
| `cacherootdir` | root folder of the caches; a relative path resolves under `TORQXDATAHOME`, and under `TORQXAPPHOME` when that is not set |
| `componentcaches` | a dict keyed on component cache name; only the names are used, so the setter's per-component settings can stay in it |

All four are required and have no default, and there is no other setting. `cachename`, `asyncprocessname` and
`cacherootdir` may be strings or symbols. Every value is converted before any is stored, so a bad one leaves
the module untouched.

## Exports

| function | description |
|---|---|
| `init[config;deps]` | validate and store the config |
| `loadcaches[]` | load each component cache of the newest static build into `.anycache.cache.<component>` |
| `requestnewcache[args]` | write a cache request; returns the path of its `args` file |
| `version` | module version |

`loadcaches` reads `<cacherootdir>/<cachename>/<cachename>/<component>/data` for every component. That path goes
through the `<cachename>` link the setter keeps on the newest completed static build, so it works in static mode
only: with no link it signals the OS "No such file or directory" error. It replaces any earlier value of
`.anycache.cache.<component>`, so call it again to refresh.

`requestnewcache` writes `args` as the file `args` in a new `<asyncprocessname>_<timestamp>` folder under
`<cacherootdir>/<cachename>` and returns its path. `args` is saved as given, and is normally a dict from each
component cache name to a dict with its `query`, a qsql string or a functional select:

```q
q1:"select from trade where date = 2026.10.28, sym=`AAPL"
q2:"select from quote where date = 2026.10.28, sym=`AAPL"
a.requestnewcache `cache1`cache2!{enlist[`query]!enlist x} each (q1;q2)
```

A functional select is the list `(?;table;where;by;columns)` with the arguments `?[t;c;b;a]` takes. Use it in
place of the strings above:

```q
q1:(?;`trade;((=;`date;2026.10.28);(=;`sym;enlist`AAPL));0b;())
q2:(?;`quote;((=;`date;2026.10.28);(=;`sym;enlist`AAPL));0b;())
```

Its arguments must already be evaluated, so symbol literals are enlisted. Raw `parse` output is not accepted.

The setter builds the newest request when `.anycache.setter.detectandwritecache[]` is called on it, and rejects
a query that is not a qsql string or functional select filtering on a date. The getter does not check the queries.

## Differences from TorQ

- TorQ's functions were `.anycache.getter.loadcaches` and `.anycache.getter.requestnewcache`, set at load. They
  are now `loadcaches` and `requestnewcache` on the module you `use` and `init`. The data still lands in
  `.anycache.cache.<component>`, so code that reads it is unchanged.
- TorQ read `cacheconfig.json`, named by `-cacheconfig` or found in the config folders. The `anycache` setting
  replaces it and the option is gone. The JSON's `getter` section, which TorQ's getter never read, is not
  carried over.
- A missing dependency or key is an error from `init` that names the module and the key.
- A relative `cacherootdir` resolves under `TORQXDATAHOME`. TorQ used it as written, so a relative path was
  relative to the working directory.
- `getcachefromdisk` is gone: it was `get hsym filepath`, and `loadcaches` now calls `get` itself.

## Testing

```q
q)k4unit:use`di.k4unit
q)k4unit.moduletest`di.anycache
```

`test.csv` (36 tests) runs from the repo root, one suite per q process. It uses a no-op logger and a fixture
static build with its `<cachename>` link, written to `/tmp/di_anycache_k4unit` and removed afterwards. It tests
each rejection by `init`, `loadcaches` against the fixture, and `requestnewcache` by reading back what it wrote,
as qsql strings and as functional selects.

## Example

```q
a:use`di.anycache
logging:use`di.util.log
config:(enlist`anycache)!enlist `cachename`asyncprocessname`cacherootdir`componentcaches!("myfirstcache";"asynccache";"/data/anycache";
  `cache1`cache2!(`datasource`staticmode!("rdb";"select by sym from trade");`datasource`staticmode!("rdb";"select by sym from quote")))
a.init[config;logging.logdict]
/ loadcaches needs a completed static build, made by the setter
a.loadcaches[]
.anycache.cache.cache1
a.requestnewcache (enlist`cache1)!enlist enlist[`query]!enlist "select from trade where date = 2026.10.28"
```
