/ mock dependencies and fixture helpers for test.csv, loaded from the repo root; init runs once per process, so run in its own q session

FIXDIR:"/tmp/di_monitor_k4unit_fixture";

/ a private module function or variable, for white-box tests
mpriv:{[f] get ` sv `.m.di.0torq.0proc.0monitor,f};
setpriv:{[f;v] (` sv `.m.di.0torq.0proc.0monitor,f) set v;};
/ f signals the module's init guard, not some other error
initerr:{[f] 1b~@[f;::;{x like "*init must be called*"}]};
/ f signals an error matching pat, not some other error
errlike:{[f;pat] @[{x[];0b};f;{[p;e] e like p}pat]};

/ capturing logger
calls:([]lvl:`symbol$();ctx:`symbol$();msg:());
resetcalls:{[] `calls set 0#calls;};
mocklogfn:{[lvl;ctx;msg] `calls insert (lvl;ctx;msg);};
logged:{[l;pat] 0<count select from calls where lvl=l,msg like pat};

/ mock timer: records addjob calls without scheduling
scheduled:([]id:`symbol$();func:();params:();period:`timespan$();mode:`short$());
mockaddjob:{[id;f;p;period;mode;opts] `scheduled insert (id;f;p;period;`short$mode);};

/ mock handlers: records each registration so tests can call the handler
handlers:([]event:`symbol$();nm:`symbol$();func:());
mockregister:{[e;ph;nm;pri;f] `handlers insert (e;nm;f);};
handler:{[e] first exec func from handlers where event=e,nm=`monitor};

/ mock servers: records the connections each startup asked for
startups:();
mockstartup:{[config] `startups set startups,enlist config`connections;};
retries:0;
.servers.retry:{[] `retries set retries+1;};

mocklog:{[] `info`warn`error!(mocklogfn[`info;;];mocklogfn[`warn;;];mocklogfn[`error;;])};
mocktimer:{[] `addjob`deletejobs`enablejobs`disablejobs`getactivejobs!(mockaddjob;{[x]};{[x]};{[x]};{[]})};
mockhandlers:{[] `register`remove`list!(mockregister;{[x;y]};{[e] ([]phase:`symbol$();name:`symbol$();priority:`long$())})};
mockservers:{[] `startup`getservers`gethandlebytype`waitfortype!(mockstartup;{[x]};{[x;y]};{[x;y;z]})};
mockdeps:{[] `log`timer`handlers`servers!(mocklog[];mocktimer[];mockhandlers[];mockservers[])};
without:{[k] k _ mockdeps[]};

/ the server table di.torq.servers keeps, with no connections
.servers.SERVERS:([]procname:`symbol$();proctype:`symbol$();hpup:`symbol$();w:`int$());
addserver:{[pn;h] `.servers.SERVERS insert (pn;`peer;`$":localhost:",string PORT;h);};

/ an upd the monitor wraps; records what it is passed
updcalls:();
upd:{[t;x] `updcalls set updcalls,enlist t;};

/ a fixture check csv: one row on two processes, one row with unparseable params
csvrows:(
  "family|metric|process|query|resultchecker|params|period|runtime";
  "datacount|tradecount|peer1;peer2|{[p] count trade}|checkcount|`varname`count`cond!(`trade;1;`morethan)|0D00:01|0D00:00:01";
  "bad|badparams|peer1|{[p] 1}|truefalse|`varname`cond!(`x;|0D00:01|0D00:00:01");
writecsv:{[] system "mkdir -p ",FIXDIR; (`$":",FIXDIR,"/monitorconfig.csv") 0: csvrows;};
basecfg:{[] `configcsv`connections!(FIXDIR,"/monitorconfig.csv";`ALL)};

/ a check dictionary for addcheck
chk:{[pn] `family`metric`process`query`resultchecker`params`period`runtime!(`fam;`met;pn;"{[p] p`n}";"checkcount";
  `varname`count`cond`n!(`n;3;`morethan;5);0D00:00:01;0D00:00:01)};
statusof:{[cid] checkstatus cid};

/ settings from the shipped settings file, parsed the way di.torq.config does
shippeddefaults:{[]
  cc:use`di.torq.config;
  (cc`init)[enlist[`log]!enlist mocklog[]];
  (cc`parsefile)["di/torq/settings/monitor.q"]
  };

/ --- real peer: a q process with a trade table and a .ps.subscribe that records its callers ---
QBIN:first system "readlink -f /proc/",(string .z.i),"/exe";
isfree:{[p] not @[{hclose hopen x;1b};(`$":localhost:",string p;100);0b]};
pickport:{[start] first (start+til 500) where isfree each start+til 500};
waitlisten:{[p] d:.z.p+0D00:00:03; while[(.z.p<d) and isfree p; system "sleep 0.05"]; not isfree p};
PORT:0N;
PH:0Ni;

spawnpeer:{[]
  system "mkdir -p ",FIXDIR;
  (`$":",FIXDIR,"/peer.q") 0: ("trade:([]sym:`a`b`c)";"subs:()";".ps.subscribe:{[t;s] subs,:t}");
  `PORT set pickport 30000+`int$.z.i mod 20000;
  system QBIN," ",FIXDIR,"/peer.q -p ",(string PORT)," -q </dev/null >/dev/null 2>&1 &";
  if[not waitlisten PORT;'"test: peer failed to listen"];
  `PH set hopen (`$":localhost:",string PORT;2000);
  };

/ a sync round trip to the peer, so its async postback is processed before this returns
flush:{[] PH"::";};

teardown:{[] if[not null PH;@[{(neg x)"exit 0";(neg x)[]};PH;()]]; system "sleep 0.2"; system "rm -rf ",FIXDIR;};
