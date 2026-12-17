# di.subcut

Slow-subscriber cutoff. A timer job checks how many bytes each open handle has queued to send (`.z.W`), and closes a handle that stays over a size limit for several checks in a row. A subscriber that falls behind therefore cannot grow a publisher's memory without bound. It is TorQ's `code/common/subscribercutoff.q` (`.subcut`) as a KDB-X module.

---

## Features

- Closes any handle whose send queue is over `subcutmaxsize` bytes for `subcutbreachlimit` checks in a row. A single spike is not enough; dropping back under the limit resets the count.
- Runs as a `di.timer` job every `subcutcheckfreq`.
- After closing a handle it calls `.z.pc` with it, as TorQ does, because KDB-X does not raise `.z.pc` for a handle the process closes itself. Under `di.torq.handlers`, `.z.pc` is its dispatcher, so the process's usual close-time cleanup (a tickerplant dropping the subscriber, client tracking, heartbeats) runs as for any disconnect. If `.z.pc` is unset nothing is called; if it fails, the error is logged.
- Off unless `subcutenabled` is set.

---

## Dependencies

Injected (both required, passed to `init`; other keys are ignored):

| Key | Contract | Used for |
|---|---|---|
| `log` | `` `info`warn`error `` each `{[ctx;msg]}` | logging each cutoff and failure |
| `timer` | must include `addjob` (di.timer `addjob.custom`) | scheduling the check |

`use`d: `di.util.cfg`, to read settings written in TOML.

---

## Settings

All four are required in `config`. `di.torq` supplies the defaults below from `di/torq/settings/default.q`, and, as TorQ's `segmentedchainedtickerplant.q` does, turns `subcutenabled` on for the `segmentedchainedtp` proctype in `di/torq/settings/segmentedchainedtp.q`.

| Key | Default | Meaning | TorQ |
|---|---|---|---|
| `subcutenabled` | `0b` | schedule the check | `.subcut.enabled` |
| `subcutmaxsize` | `100000000` | bytes queued to one handle that count as a breach | `.subcut.maxsize` |
| `subcutbreachlimit` | `3` | breaches in a row before the handle is closed | `.subcut.breachlimit` |
| `subcutcheckfreq` | `0D00:01` | time between checks; a bare number is seconds | `.subcut.checkfreq` |

`subcutmaxsize` and `subcutbreachlimit` are re-read on a later `init`; `subcutenabled` and `subcutcheckfreq` take effect only on the first enabled `init`, which adds the timer job.

---

## Initialisation

Under `di.torq` nothing is needed: it calls `init` on every process, and it is already on for `segmentedchainedtp`. To enable it on another process, set it in that process's settings:

```toml
subcutenabled = true
```

Standalone:

```q
logging:use`di.util.log
tm:use`di.timer
tm.init logging.logdict
sc:use`di.subcut
cfg:`subcutenabled`subcutmaxsize`subcutbreachlimit`subcutcheckfreq!(1b;100000000;3;0D00:01)
sc.init[cfg;`log`timer!(logging.logdict`log;enlist[`addjob]!enlist tm.addjob.custom)]
```

---

## Exported Functions

### `init[config;deps]`
Validates `deps` and `config`, signalling `di.subcut: ...` if anything is missing. If `subcutenabled`, adds the timer job `` `subcut ``. A second `init` adds no second job.

### `getstate[]`
The current breach counts, a dict of handle to consecutive checks over the limit. A handle under the limit is absent.
```q
sc.getstate[]   / 12| 2  - handle 12 is one check away from being closed at the default limit
```

### `version`
The module version string.

---

## Differences from TorQ

- Settings come from `config`, not `.subcut` globals; dependencies are injected, not `.lg`/`.timer`.
- An unset or failing `.z.pc` is skipped or logged; TorQ calls `.z.pc[h]` unguarded.
- Breach counts are rebuilt from `.z.W` on every check, so closed handles drop out. TorQ's `.subcut.state` keeps them, with null counts, for the life of the process.
- The failed-close log includes the error text.
- If `timer` is not supplied, `init` signals; TorQ logged an error and carried on without the check.

---

## Running Tests

From the repo root, with the repo on `QPATH`:

```q
q)k4unit:use`di.k4unit
q)k4unit.moduletest`di.subcut
```

The suite starts plain q peer processes on free local ports and makes one a real slow subscriber: it blocks the peer in `system "sleep 3"` and queues 20MB to it, so `.z.W` genuinely backs up.
