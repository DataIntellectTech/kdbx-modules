#!/bin/sh
# run.sh [proc ...] - start the ticker stack, as its bin/run.sh does but without rlwrap: the same
# processes, ports and screen sessions (screen -r rdb1 to attach, Ctrl-A D to detach).
# procs: tp rdb1 rdb2 eod hdb reference gw tca feed (default: all, in order). Stop with $TICKER/bin/stop.sh
R=${TICKER:-$HOME/projects/ticker}; cd "$R" || exit 1
# r.q cds to <logdir>/sym for its end of day: that is the HDB
mkdir -p data/hdb logs; [ -e data/sym ] || ln -s hdb data/sym
start(){ n=$1; shift; printf 'logfile %s/logs/%s.log\nlogfile flush 1\ndeflog on\n' "$R" "$n" >"$R/logs/.$n.rc"
 screen -dmS "$n" -h 10000 -c "$R/logs/.$n.rc" sh -c "cd $R/code && exec q $*"; echo "started $n"; }
for p in ${@:-tp rdb1 rdb2 eod hdb reference gw tca feed}; do case $p in
 tp)   start tp   tick.q sym "$R/data" -p 5010;;
 rdb1) sleep 1; start rdb1  tick/r.q :5010 :5012 -p 5011 -tabs quote,trade -eod 5017;;
 rdb2) start rdb2  tick/r.q :5010 :5012 -p 5016 -tabs execs,orders,routes -eod 5017;;
 eod)  start eod   tick/writer.q -p 5017 -tp 5010;;
 hdb)  start hdb  hdb.q "$R/data/hdb" -p 5012;;
 reference) start reference reference.q -p 5018;;
 gw)   sleep 2; start gw gwOld.q -p 5013;;
 tca)  start tca  tca.q -p 5014;;
 feed) start feed feed.q -p 5015;;
 *) echo "unknown proc $p"; exit 1;;
esac; done
