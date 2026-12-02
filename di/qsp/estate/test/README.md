# testexec

A small estate for di.qsp.estate's tests (`../test.csv`): two data processes, a deferred-sync
gateway with `../exec.q`, a compiler (`qsp.planner` with `qsp.executors`) with the policy and
catalogue here, and a driver that sends the compiler queries as a gateway does, synchronously and
asynchronously, and saves what it got. The tests start each as its own process.

| file | what |
|---|---|
| `data.q` | the tables: `trade` (today's rows, no date column, as an RDB holds them) and `inst` |
| `gw.q` | a minimal deferred-sync gateway - the request table `exec.q` builds on - then `exec.q` |
| `compiler.q` | qsp as a planner over `policy/` and `catalogue.csv` |
| `drive.q` | a gateway client of the compiler: each query sync, then all at once async |
