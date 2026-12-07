/ fixtures for test.csv, loaded from the repo root; expected messages are TorQ's, from code/common/monitoringchecks.q

mpriv:{[f] get ` sv `.m.di.0torq.0checks,f};

/ a table with rows 0 to 9 seconds before T
T:2026.01.02D12:00:00;
trade:([]time:T-0D00:00:01*til 10;sym:10#`a);
quote:([]time:T-0D00:10*1+til 3;sym:3#`a);

/ the single message of a failing check
msgof:{[r] first r`messages};

/ tables with a date column, for hdbdatecheck: t1 has rows on D, t2 has none
D:2026.01.02;
t1:([]date:D,D-1;x:1 2);
t2:([]date:enlist D-1;x:enlist 1);

/ a peer that is busy, so data sent to it queues in .z.W
QBIN:first system "readlink -f /proc/",(string .z.i),"/exe";
isfree:{[p] not @[{hclose hopen x;1b};(`$":localhost:",string p;100);0b]};
pickport:{[start] first (start+til 500) where isfree each start+til 500};
waitlisten:{[p] d:.z.p+0D00:00:03; while[(.z.p<d) and isfree p; system "sleep 0.05"]; not isfree p};
SH:0Ni;
backlog:{[]
  p:pickport 30000+`int$.z.i mod 20000;
  system QBIN," -p ",(string p)," -q </dev/null >/dev/null 2>&1 &";
  if[not waitlisten p;'"test: peer failed to listen"];
  `SH set hopen (`$":localhost:",string p;2000);
  (neg SH)"system \"sleep 2\"";
  (neg SH) 50000000#0x00;
  };
teardown:{[] if[not null SH;@[{(neg x)"exit 0";(neg x)[]};SH;()]];};
