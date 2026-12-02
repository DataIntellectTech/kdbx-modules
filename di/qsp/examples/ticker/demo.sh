#!/usr/bin/env bash
# demo.sh [stop] - the ticker estate's qsp side, for a demo: the compiler on 5020 and the gateway that
# runs its plans on 5023, each in a screen session (screen -r compiler; Ctrl-A D to leave).
# Run from the repository root, with the ticker stack up (run.sh) and its history written (backfill.q).
# Everything is in this directory, for a demo only: the logins (ticker-users.txt, password demo), the
# plan key the compiler seals with (keys/plans) and the receipt key (keys/receipts). Never use them for
# anything real - anyone with this repository can sign as this compiler.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
EX="$ROOT/di/qsp/examples/ticker"
TICKER="${TICKER:-$HOME/projects/ticker}"
if [[ "${1:-}" == "stop" ]]; then
  screen -S compiler -X quit 2>/dev/null && echo "stopped compiler" || true
  screen -S gw-exec -X quit 2>/dev/null && echo "stopped gw-exec" || true
  exit 0
fi
command -v screen >/dev/null || { echo "demo.sh: needs screen"; exit 1; }
[[ -d "$TICKER/code" ]] || { echo "demo.sh: no ticker at $TICKER - set TICKER"; exit 1; }
(exec 3<>/dev/tcp/127.0.0.1/5013) 2>/dev/null || { echo "demo.sh: the ticker stack isn't up: di/qsp/examples/ticker/run.sh"; exit 1; }
chmod 600 "$EX"/keys/*/*.key "$EX"/keys/plans/gw/*.key "$EX/ticker-users.txt" 2>/dev/null || true
for p in 5020 5023; do ! (exec 3<>/dev/tcp/127.0.0.1/$p) 2>/dev/null || { echo "demo.sh: port $p is taken (demo.sh stop?)"; exit 1; }; done
cd "$ROOT"
screen -dmS compiler sh -c "q di/qsp/examples/ticker/compiler.q -p 5020 -keys $EX/keys/plans -exec gw=localhost:5023 -U $EX/ticker-users.txt"
screen -dmS gw-exec sh -c "cd $TICKER/code && q $EX/gw-exec.q -p 5023 -plankeys $EX/keys/plans/gw -agents qsp"
for _ in $(seq 1 30); do (exec 3<>/dev/tcp/127.0.0.1/5020) 2>/dev/null && break; sleep 0.5; done
cat <<MSG

  the ticker estate, governed by qsp
  compiler   localhost:5020   (screen -r compiler)     gateway executor  localhost:5023 (screen -r gw-exec)
  logins     gateway, trader1, trader2, tca1, tca2, delayed1, llm1, comp1 - password demo
  try        q) h:hopen \`:localhost:5020:gateway:demo
             q) h(\`.qsp.api;\`estate)
             q) h(\`.qsp.execasr;"select n:count sym by sym from trade where date=.z.D";\`trader1)
  stop       di/qsp/examples/ticker/demo.sh stop

MSG
