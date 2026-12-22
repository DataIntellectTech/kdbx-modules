# state

Snapshot and track the state of a q process over time — every namespace, variable, view, system
setting, and optional environment variables and IPC handles — and report what changed between
snapshots or across a timeline.

```q
q)st:use`di.state
q)st.setstate`before
q)qsp:use`di.qsp
q)\l /data/hdb
q)st.setstate`after
q)select ns,name,kind,change,detail from st.explain st.collapse st.comparestate[`before;`after]
```

## Snapshot modes

`di.state` supports three state representations, and `diff` compares any combination of them
seamlessly:

| Mode | Captured by | Live refs? | Best for |
|------|-------------|------------|----------|
| `full` | `getstate[]` / `setstate` / `checkpoint` | Yes | Short dev/test comparisons where full values are needed |
| `hybrid` | `snapshot` / `setsnapshot` / `checkpointsnap` | **No** | Config drift, timers, production monitoring, saving to disk |
| `fp` | `fingerprint` / `setfingerprint` / `checkpointfp` | **No** | Minimal-size snapshots where no values should be retained |

In **hybrid** mode, values whose serialised size (`-22!`) is at most `cfg`valuelimit` (default
64KB) are detached via round-trip serialisation so they hold zero references to live objects while
preserving readable `before -> after` diffs (functions, config scalars, small dicts/tables). Values
above `valuelimit` (or unserialisable) are replaced by a structured fingerprint:

```q
`type`count`attrs`size`md5`meta
```

where `meta` holds `col!typechar` for tables and keyed tables so schema and row-count changes are
still explained without holding references to the table data.

A fingerprint only sees what it records. Above `hashlimit` (10MB serialised by default) there is
no MD5, so a change that keeps the count, size, schema and attributes the same — rewriting values
in place — is not detected. Between `valuelimit` and `hashlimit` the value is serialised and hashed
on every capture, which costs time. Ignore hot tables, or raise `hashlimit` if you need to see such
changes.

## Capturing

| Function | Description |
|----------|-------------|
| `setstate[name]` | Capture a full state under `name` (symbol atom). |
| `setsnapshot[name]` | Capture a hybrid snapshot under `name` (zero live references). |
| `setfingerprint[name]` | Capture a pure fingerprint under `name` (zero live references, no raw values). |
| `addstate[name;state]` | Register a state taken elsewhere (disk or IPC). |
| `statenames[]` | Names of saved states, oldest first. |
| `snapshots[]` | Metadata table for all saved states: `name`, `ts`, `mode`, `nvars`, `nns`, `dur`. |
| `dropstate[name]` | Forget a saved state. |
| `getstate[]` | Capture the current full state without saving it. |
| `snapshot[state]` | Convert a state to hybrid mode. |
| `fingerprint[state]` | Convert a state to pure fingerprint mode. |

The module captures `startup` when loaded (excluding `\d` and `\e`, which differ during module
load), which `sincestartup[]` compares against. `startup` is a hybrid snapshot, so loading the
module holds no references to the process's data.

A capture records:

- **namespaces**, top level and nested, except q's built-ins (`.q` `.Q` `.h` `.j` `.o`), which
  are ignored by default (identified strictly as symbol-keyed dictionaries whose
  first key is `` ` `` and first value is `(::)`). The module's own namespace is never captured.
- **variables**, by fully qualified name, with attributes recorded separately (`attrsof`) because
  q applies attributes in place.
- **views**, by their definition string (`-3!`) without evaluating them when `evalviews` is `0b`
  (default). Set `evalviews:1b` via `configure` to evaluate views instead.
- **system settings**: `\c` `\C` `\d` `\e` `\g` `\o` `\p` `\P` `\s` `\t` `\T` `\W` `\z` `\cd`,
  plus `\w` memory limit when `capturememlimit` is `1b`. `\S` is never captured.
- **environment variables** (`kind=`env`), opt-in via `captureenv`.
- **open IPC handles** (`kind=`handle`, from `.z.W`), opt-in via `capturehandles`.

## Checkpoints, changelog & history over time

| Function | Description |
|----------|-------------|
| `checkpoint[name]` | Single-pass full capture: diffs against the last saved capture (`setstate`, `setsnapshot`, a checkpoint, or the state when the module loaded), saves under `name`, appends any changes to `changelog`, and returns the diff. A change that `audit` has logged since that capture is not logged again; a change made any other way (a timer, the console) still is. |
| `checkpointsnap[name]` | Single-pass hybrid snapshot checkpoint (recommended for timers/monitors). |
| `checkpointfp[name]` | Single-pass fingerprint checkpoint. |
| `history[target]` | Walks all saved states in chronological order and returns every change matching `target` (a variable name, namespace, or list of names; pass `::` or `` ` `` for all changes). Columns: `ts`, `snap`, `ns`, `name`, `kind`, `change`, `before`, `after`, `detail`. |
| `changelog[]` | Append-only audit table populated by `checkpoint*` and `audit` hooks. Columns: `ts`, `snap`, `user`, `handle`, `query`, `ns`, `name`, `kind`, `change`, `before`, `after`, `detail`. `detail` is worked out from the captured values; `before` and `after` are stored as in a hybrid snapshot (small values detached, large ones fingerprinted) whatever the capture mode, so the log holds no references to live data. |
| `clearchangelog[]` | Clear the changelog table. |

## Reports & structured diffs

| Function | Description |
|----------|-------------|
| `comparestate[name1;name2]` | What changed from saved state `name1` to `name2`. |
| `lastchanges[]` | What changed between the last two captures. |
| `sincelast[]` | What changed since the last capture, without capturing. |
| `sincestartup[]` | What changed since the module loaded. |
| `diff[state1;state2]` | What changed between any two states (any mix of full, hybrid, and fingerprint). |
| `around[f;args]` | Apply `f . args` with error trapping. Returns `` `result`error`changes ``; if `f` signals an error, `result` is `(::)`, `error` holds the error string, and `changes` still reports any partial side effects mutated before the failure. Captures in `aroundmode` (`` `full `` by default): a full capture holds references, so if `f` writes to a large table, q copies it first. `` `hybrid `` avoids the copy but, like any hybrid snapshot, can miss in-place changes to values above `hashlimit`; or `ignore` the table. |
| `explain[report]` | Add a human-readable `detail` column: function source diffs, dictionary key diffs, table row/schema/attribute deltas, fingerprint summaries, and concise shapes for added/removed items. |
| `dictdiff[d1;d2]` | Key-level diff table (`keycol`, `change`, `before`, `after`) between two dictionaries. |
| `collapse[report]` | Fold each added or removed namespace to its single `ns` row. |
| `summary[report]` | One row per namespace counting `nsadded`, `nsremoved`, `added`, `changed`, `removed`. |

Each report has one row per change, sorted by `ns`, `kind`, and `name`:

| Column | Type | Description |
|--------|------|-------------|
| `ns` | `symbol` | Namespace (` . ` for root, ` \ ` for system settings, `env` for env vars, `handles` for IPC handles). |
| `name` | `symbol` | Fully qualified name (bare for root variables). |
| `kind` | `symbol` | `` `ns ``, `` `var ``, `` `view ``, `` `sys ``, `` `env ``, or `` `handle ``. |
| `change` | `symbol` | `` `added ``, `` `removed ``, or `` `changed ``. |
| `before` | any | Value (or fingerprint) in the first state, or `::`. |
| `after` | any | Value (or fingerprint) in the second state, or `::`. |

## Capture-time & report-time filtering

| Function | Description |
|----------|-------------|
| `ignore[names]` | Exclude names/namespaces at **capture time** (never read, evaluated, hashed, or retained) and at report time. `` `. `` excludes root variables (without hiding system settings); `` `$"\\" `` excludes system settings. |
| `unignore[names]` | Remove names from the ignore list. |
| `ignored[]` | Current ignore list (defaults to `` `.q`.Q`.h`.j`.o`.z.ex`.z.ey ``: q's built-in namespaces, which almost never change and are most of the cost of a capture, and two names the debugger sets). |
| `watch[names]` | Allowlist: restrict capture and reports to matching names/namespaces (e.g. `` st.watch `.api`.cfg`.z,`$"\\" ``). Empty list watches everything not ignored. |
| `unwatch[names]` | Remove names from the allowlist. |
| `watched[]` | Current allowlist. |

## IPC attribution hooks

| Function | Description |
|----------|-------------|
| `audit[opts]` | Wrap IPC handlers to capture before/after around each query and log any state mutation to `changelog` with `.z.u`, `.z.w`, and the query string. `opts` can be `::` (defaults to `` `pg`ps ``), a handler symbol/list from `` `pg`ps`ph`pp`ws ``, or a dict with optional keys `handlers`, `mode` (`` `hybrid `` default), and `onchange` (callback `{[rows] ...}`). Calling `audit` again sets `mode` and `onchange` for every wrapped handler. `pg` and `ps` fall back to `value` when not defined, as q does; `ph`, `pp` and `ws` must already be defined. Original handlers, results and errors are preserved. |
| `unaudit[]` | Restore the original handlers (or delete them if none existed prior to `audit`). A handler that something replaced or removed after `audit` is left as it is, with a warning on stderr. |
| `auditing[]` | Active audited handlers. |

Auditing never changes what a query gives: if a capture or the log fails, the query still runs and
the failure goes to stderr. In multithreaded input mode (negative `-p`) handlers cannot write
globals, so nothing is logged. Each audited query costs two captures — around a millisecond with a
`watch` list on code and config — so watch narrowly on busy processes.

A functional query on a q built-in, such as ``(set;`.cfg.x;1)``, is logged with the built-in's
name rather than its k source.

## Persistence & export

| Function | Description |
|----------|-------------|
| `savestate[path;x]` | Save a saved state name or state dict to `path` (string or symbol). `full` states are converted to `hybrid` automatically so large tables are not dumped to disk. Returns the `hsym` path. |
| `loadstate[path;name]` | Load a saved state from `path` and register it under `name`. |
| `tojson[report]` | Serialise any report or `changelog[]` to a JSON string (adds `detail` if missing and safely formats complex q values). Values are kept whole, up to 4000 characters, with functions as their source including line breaks, so `viewer/index.html` can show them side by side. |
| `tocsv[report]` | Serialise any report or `changelog[]` to CSV lines, with values cut to 60 characters on one line. |

## Configuration

Read with `config[]` and update with `configure[dict]`:

| Key | Default | Description |
|-----|---------|-------------|
| `hashlimit` | `10000000` | Max serialised bytes to MD5-hash in fingerprints (`0` disables MD5). |
| `valuelimit` | `65536` | Max serialised bytes kept as a detached value in hybrid snapshots. |
| `evalviews` | `0b` | `0b`: record view definitions without evaluating; `1b`: evaluate views. |
| `maxstates` | `0N` | Max saved states retained (a positive count, or `0N` = unlimited; oldest evicted when exceeded). |
| `maxhistory` | `10000` | Max rows retained in `changelog` (a positive count, or `0N` = unlimited). |
| `captureenv` | `` 0#` `` | Symbol list of environment variable names to track. |
| `capturehandles` | `0b` | `1b`: track open IPC handles from `.z.W`. |
| `capturememlimit` | `0b` | `1b`: track `\w` memory limit as `\w` under `sys`. |
| `aroundmode` | `` `full `` | Capture mode for `around`: `` `full ``, `` `hybrid `` or `` `fp ``. See `around`. |

## Checking modules

`bin/check.q` loads each module in a fresh q process between two captures and reports anything
changed outside `.m` (with `explain` details), including redefined built-ins in `.q` and `.Q`. It quotes shell paths safely and supports both
Unix and Windows.

```sh
q di/state/bin/check.q -q                      # every module beside this one
q di/state/bin/check.q -dir path/to/di -q      # every module in another directory
q di/state/bin/check.q -mod qsp os -q          # only these
```

It exits 1 if any module changed something or failed to load, so it can run in CI.

## Tests

```sh
q
q)k4unit:use`di.k4unit
q)k4unit.moduletest`di.state
```
