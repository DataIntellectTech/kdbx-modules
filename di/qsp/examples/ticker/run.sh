#!/bin/sh
# run.sh [proc ...] - (re)start the ticker stack, as its bin/run.sh does but without rlwrap: the same
# processes, ports and screen sessions (screen -r rdb1 to attach, Ctrl-A D to detach).
# procs: tp rdb1 rdb2 eod hdb reference gw tca feed (default: all, in order). Stop with run.sh stop.
# TICKER_BASE moves every port (default 5010: tp 5010 .. reference 5018; demo.sh's compiler is base+10
# and its gateway base+13), for a host where 5010-5023 are someone else's. TICKER_BIND=127.0.0.1 listens
# on this host only: the ticker's processes have no logins, so on a shared host anyone could otherwise
# go round qsp to the data. Its gwOld.q and feed.q read TICKER_BASE too.
# The processes queries run on - rdb1, rdb2, hdb, reference - stop a query after TICKER_TIMEOUT seconds
# (q's -T, default 30) and may use TICKER_MEM MB (-w, default 2000); qsp reports the strictest of them
# to the agent as its limits. The tickerplant, feed and end-of-day writer get neither.
# Safe to run again: a proc already running is stopped first, each proc is started only once the one
# before it is listening, and a tickerplant log left corrupt by a kill mid-write is cut back to its
# last whole message (the tickerplant refuses to start on it), the original kept beside it.
R=${TICKER:-$HOME/projects/ticker}; cd "$R" || exit 1
B=${TICKER_BASE:-5010}; export TICKER_BASE=$B; L=${TICKER_BIND:+$TICKER_BIND:}
Q="-T ${TICKER_TIMEOUT:-30} -w ${TICKER_MEM:-5000}"
# r.q cds to <logdir>/sym for its end of day: that is the HDB
mkdir -p data/hdb logs; [ -e data/sym ] || ln -s hdb data/sym
port(){ case $1 in tp) o=0;; rdb1) o=1;; hdb) o=2;; gw) o=3;; tca) o=4;; feed) o=5;; rdb2) o=6;; eod) o=7;; reference) o=8;;
 *) echo "unknown proc $1" >&2; exit 1;; esac; echo $((B+o)); }
up(){ ss -ltnH "sport = :$1" 2>/dev/null | grep -q .; }
pid(){ ss -ltnpH "sport = :$1" 2>/dev/null | sed -n 's/.*pid=\([0-9]*\).*/\1/p' | head -1; }
stop(){ n=$1; p=$(port "$n"); k=$(pid "$p")
 if [ -n "$k" ]; then kill -TERM "$k" 2>/dev/null   # TERM, so the tickerplant closes its log cleanly
  i=0; while kill -0 "$k" 2>/dev/null && [ $i -lt 50 ]; do sleep 0.1; i=$((i+1)); done
  kill -9 "$k" 2>/dev/null; echo "stopped $n"; fi
 screen -S "$n" -X quit >/dev/null 2>&1; }
# today's tickerplant log, cut back to its last whole message if a kill left it corrupt
mendlog(){ f="$R/data/sym$(date -u +%Y.%m.%d)"; [ -s "$f" ] || return 0
 n=$(printf 'r:-11!(-2;`$":%s");-1 $[0>type r;"";string last r];exit 0\n' "$f" | q -q 2>/dev/null | tail -1)
 [ -n "$n" ] || return 0
 cp "$f" "$f.corrupt" && truncate -s "$n" "$f" && echo "mended $f: cut to $n bytes, the original kept as $f.corrupt"; }
start(){ n=$1; shift; printf 'logfile %s/logs/%s.log\nlogfile flush 1\ndeflog on\n' "$R" "$n" >"$R/logs/.$n.rc"
 screen -dmS "$n" -h 10000 -c "$R/logs/.$n.rc" sh -c "cd $R/code && exec q $*"
 p=$(port "$n"); i=0
 until up "$p"; do
  if [ $i -ge 300 ] || ! screen -ls "$n" | grep -q "[0-9]\.$n[[:space:]]"; then
   echo "$n did not start (port $p): the end of logs/$n.log -"; tail -n 15 "$R/logs/$n.log" | tr -d '\033' ; exit 1; fi
  sleep 0.1; i=$((i+1)); done
 echo "started $n (port $p)"; }
all="tp rdb1 rdb2 eod hdb reference gw tca feed"
if [ "${1:-}" = stop ]; then shift; for p in $(echo ${*:-$all} | tr ' ' '\n' | tac); do port "$p" >/dev/null || exit 1; stop "$p"; done; exit 0; fi
procs=${*:-$all}
for p in $procs; do port "$p" >/dev/null || exit 1; done
# stop in reverse, so nothing is left subscribed to a process about to go
for p in $(echo $procs | tr ' ' '\n' | tac); do stop "$p"; done
screen -wipe >/dev/null 2>&1
P(){ port "$1"; }
for p in $procs; do case $p in
 tp)   mendlog; start tp tick.q sym "$R/data" -p "$L$(P tp)";;
 rdb1) start rdb1 tick/r.q ":$(P tp)" ":$(P hdb)" -p "$L$(P rdb1)" -tabs quote,trade -eod "$(P eod)" $Q;;
 rdb2) start rdb2 tick/r.q ":$(P tp)" ":$(P hdb)" -p "$L$(P rdb2)" -tabs execs,orders,routes -eod "$(P eod)" $Q;;
 eod)  start eod tick/writer.q -p "$L$(P eod)" -hdb "$(P hdb)";;
 hdb)  start hdb hdb.q "$R/data/hdb" -p "$L$(P hdb)" $Q;;
 reference) start reference reference.q -p "$L$(P reference)" $Q;;
 gw)   start gw gwOld.q -p "$L$(P gw)";;
 tca)  start tca tca.q "$(P tp)" -p "$L$(P tca)";;
 feed) start feed feed.q -p "$L$(P feed)";;
esac; done
