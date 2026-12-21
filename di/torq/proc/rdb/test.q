/ fixture helpers for di.torq.proc.rdb's end-of-day tests, loaded from the repo root
/ init runs against mocked servers with no tickerplant, so it stops at the tickerplant wait; the hdb reload goes to handle 0

BASE:"/tmp/di_rdb_k4unit_",string .z.i;
D:2026.01.01;

chk:{[d] `LAST set d; all value d};

calls:([]lvl:`symbol$();ctx:`symbol$();msg:());
mocklogfn:{[lvl;ctx;msg] `calls upsert `lvl`ctx`msg!(lvl;ctx;msg);};
reclog:`info`warn`error!(mocklogfn[`info;;];mocklogfn[`warn;;];mocklogfn[`error;;]);

/ servers mock: no tickerplant comes up; the one hdb is this process
servers:`startup`waitfortype`getservers!({[c]};{[t;to;p] 0b};{[t] ([]w:enlist 0i)});
deps:`log`timer`servers!(reclog;`addjob`deletejobs!({[a;b;c;d;e;f]};{[x]});servers);

/ the hdb reload the rdb sends, answered here
RELOADED:0b;
.hdb.reload:{[] `RELOADED set 1b};

/ what a postreplay hook saw: its arguments, the trade count and sym attribute, and whether the hdb had reloaded
POST:();
recpost:{[d;p] `POST set (d;p;count trade;attr trade`sym;RELOADED)};

/ a fresh rdb on config c: init stops at the tickerplant wait; every other root table is ignored at end of day
freshrdb:{[c]
  `calls set 0#calls;
  `RELOADED set 0b;
  `POST set ();
  system "rm -rf ",BASE;
  ![`.;();0b;`trade`quote];
  c:(`hdbdir`tpwaittimeout`ignorelist!(BASE,"/hdb";1;`heartbeat`logmsg,tables`.)),c;
  e:@[rdb.init[;deps];c;{x}];
  if[not e like "*no tickerplant connection*";'"freshrdb: unexpected init result: ",-3!e];
  `trade set ([]time:2026.01.01D09:00+til 3;sym:`g#`b`a`b;price:1 2 3f);
  `quote set ([]time:2026.01.01D09:00+til 2;sym:`g#`a`b;bid:2#1f);
  };

/ true if the module's private namespace holds no trade table
nomodtrade:{[] not `trade in key .m.di.0torq.0proc.0rdb};

/ upd appends a table, a list of columns and a single row to the root table
updpayloads:{[]
  freshrdb ()!();
  upd[`trade;([]time:enlist 2026.01.01D10:00;sym:enlist`c;price:enlist 4f)];
  upd[`trade;(2026.01.01D10:01 2026.01.01D10:02;`d`e;5 6f)];
  upd[`trade;(2026.01.01D10:03;`f;7f)];
  chk `prices`gattr`root!(1 2 3 4 5 6 7f~trade`price;`g=attr trade`sym;nomodtrade[])
  };

/ -11! replay of a tickerplant log drives the published upd into the root table
updreplay:{[]
  freshrdb ()!();
  f:hsym `$BASE,"/tplog";
  f set ();
  h:hopen f;
  h enlist (`upd;`trade;(2026.01.01D10:00 2026.01.01D10:01;`c`d;4 5f));
  h enlist (`upd;`trade;(2026.01.01D10:02;`e;6f));
  hclose h;
  n:-11!f;
  chk `msgs`prices`root!(2=n;1 2 3 4 5 6f~trade`price;nomodtrade[])
  };

/ upd appends in place: one row onto a 1M-row table allocates under 1MB
updinplace:{[]
  freshrdb ()!();
  n:1000000;
  `trade set ([]time:n#2026.01.01D09:00;sym:`g#n#`a`b;price:n#1f);
  b:last system "ts upd[`trade;([]time:enlist 2026.01.01D10:00;sym:enlist`c;price:enlist 4f)]";
  chk `rows`bytes!((n+1)=count trade;b<1000000)
  };

/ a saved column from the hdb partition
disk:{[t;c] (get ` sv (hsym`$BASE),`hdb,(`$string D),t,`) c};

/ standalone end of day keeps g# on sym after the clear
gattr:{[]
  freshrdb ()!();
  rdb.endofday D;
  chk `cleared`trade`quote`saved`reloaded!(0=count[trade]+count quote;`g=attr trade`sym;`g=attr quote`sym;3=count disk[`trade;`price];RELOADED)
  };

/ a config savedownmanipulation is applied once before the save
manipulation:{[]
  freshrdb (enlist`savedownmanipulation)!enlist enlist[`trade]!enlist {update price:2*price from x};
  rdb.endofday D;
  2 4 6f~asc disk[`trade;`price]
  };

/ a config postreplay is called with the hdb dir and date after the clear and reapply, before the hdb reload
postreplay:{[]
  freshrdb (enlist`postreplay)!enlist recpost;
  rdb.endofday D;
  chk `args`cleared`gattr`beforereload`reloaded!((hsym`$BASE,"/hdb";D)~2#POST;0=POST 2;`g=POST 3;not POST 4;RELOADED)
  };

/ a failing postreplay propagates out of end of day: saved and cleared, no hdb reload
failedpostreplay:{[]
  freshrdb (enlist`postreplay)!enlist {[d;p] '"boom"};
  e:@[rdb.endofday;D;{x}];
  chk `signalled`saved`cleared`noreload!(e~"boom";3=count disk[`trade;`price];0=count trade;not RELOADED)
  };

/ with reloadenabled the end of day escapes before postreplay
reloadenabled:{[]
  freshrdb `reloadenabled`postreplay!(1b;recpost);
  rdb.endofday D;
  chk `nopost`noreload`kept!(()~POST;not RELOADED;3=count trade)
  };

/ the rdb's partition list, and setting it in the module's private namespace
partition:{[] .m.di.0torq.0proc.0rdb.partition};
setpartition:{[d] set[`.m.di.0torq.0proc.0rdb.partition;enlist d];};

/ init holds today and getattributes reports it, with each root table's columns; a standalone end of day moves the partition on
attributes:{[]
  freshrdb ()!();
  p:partition[];
  a:.m.di.0torq.0proc.0rdb.getattributes[];
  setpartition D;
  rdb.endofday D;
  chk `today`attrs`schema`moved!(p~enlist .z.d;(`partition`tables`schema!(enlist .z.d;t;t!{cols `.[x]} each t:tables`.))~a;
    (`time`sym`price)~a[`schema;`trade];partition[]~enlist D+1)
  };

/ with reloadenabled the rdb holds both days until the wdb's reload drops the old one
reloadpartition:{[]
  freshrdb (enlist`reloadenabled)!enlist 1b;
  setpartition D;
  rdb.endofday D;
  b:partition[];
  rdb.reload D;
  chk `both`dropped!(b~D,D+1;partition[]~enlist D+1)
  };

/ a spawned q answers .sub.subscribe as a segmented tickerplant, found through a real di.torq.servers
TPPORT:25963;
TPH:0Ni;
hcalls:([]ev:`symbol$();nm:`symbol$();fn:());
rechandlers:`register`remove`list!({[ev;ph;nm;pri;fn] `hcalls upsert (ev;nm;fn);};{[ev;ph;nm]};{[ev]});
svc:use`di.torq.servers;
use`di.subscriptions;

starttp:{[]
  system "mkdir -p ",BASE;
  f:BASE,"/faketp.q";
  (hsym `$f) 0: ("sc:`trade`quote!(([]time:`timestamp$();sym:`symbol$();price:`float$());([]time:`timestamp$();sym:`symbol$();bid:`float$()));";
    "tptype:`segmented;";
    "tablelist:{key sc};";
    "subdetails:{[t;s] `schemalist`logfilelist`rowcounts`date`logdir!({(x;sc x)} each (),t;();(key sc)!0 0;.z.D;`)};");
  system "timeout 300 ",(first .z.X)," ",f," -p ",(string TPPORT)," -q </dev/null >/dev/null 2>&1 &";
  n:0;
  while[(null TPH) and 50>n+:1;`TPH set @[hopen;(`$"::",string TPPORT;200);{0Ni}];if[null TPH;system "sleep 0.1"]];
  if[null TPH;'"starttp: the fake tickerplant did not start on port ",string TPPORT];
  };

stoptp:{[] @[{neg[x]"exit 0";neg[x][]};TPH;::]; @[hclose;TPH;::]; `TPH set 0Ni;};

/ a spawned tickerplant and servers connected to it, once per process
tpup:{[]
  if[not null TPH;:()];
  starttp[];
  (hsym `$BASE,"/process.csv") 0: ("host,port,proctype,procname";"localhost,",(string TPPORT),",tickerplant,tickerplant1");
  svc.init `log`timer`handlers`proctype`procname`processcsv`connections`discoveryregister`connectionsfromdiscovery!(reclog;deps`timer;rechandlers;`rdb;`rdb1;BASE,"/process.csv";`tickerplant;0b;0b);
  .servers.startup ()!();
  };

/ init subscribing to the spawned tickerplant, with extra config c
tpinit:{[c]
  tpup[];
  `hcalls set 0#hcalls;
  delete from `.sub.SUBSCRIPTIONS;
  d:deps,`servers`handlers!(@[servers;`waitfortype;:;{[t;to;p] 1b}];rechandlers);
  rdb.init[((use`di.torq.config)[`parsefile] "di/torq/settings/default.q"),(`hdbdir`ignorelist!(BASE,"/hdb";`heartbeat`logmsg,tables`.)),c;d];
  };

/ with replay off init registers no observer, so the rdb stays up on tickerplant loss
tplossnoreplay:{[] tpinit (enlist`replaylog)!enlist 0b; 0=count select from hcalls where ev=`.z.pc,nm=`rdb};

/ init watches the subscription handle for a close; a close on another handle leaves the rdb running
tplossobserver:{[]
  tpinit ()!();
  f:last exec fn from hcalls where ev=`.z.pc,nm=`rdb;
  t:.m.di.0torq.0proc.0rdb.tph;
  f t+1000i;
  r:chk `registered`subhandle`othersurvives!(100h<=type f;t in exec w from .sub.SUBSCRIPTIONS;1b);
  stoptp[];
  r
  };

/ run the observer in a child process and check it reached the handler and the handler exited 1 (9: it did not exit)
tplossexit:{[]
  f:BASE,"/child.q";
  (hsym `$f) 0: ("rdb:use`di.torq.proc.rdb;";"system \"l di/torq/proc/rdb/test.q\";";"BASE:\"",BASE,"\";";"TPPORT:25964;";
    "tplossobserver[];";"-1 \"callinghandler\";";"@[last exec fn from hcalls where ev=`.z.pc,nm=`rdb;.m.di.0torq.0proc.0rdb.tph;{exit 2}];";"exit 9;");
  (hsym `$BASE,"/child.sh") 0: enlist "timeout 30 ",(first .z.X)," ",f," -q </dev/null 2>/dev/null; echo $?";
  r:system "sh ",BASE,"/child.sh";
  (any r~\:"callinghandler")&(enlist"1")~last r
  };
