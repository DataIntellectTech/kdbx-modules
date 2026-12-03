/ mock dependencies and fixture helpers for test.csv, loaded from the repo root; init runs once per process, so run in its own q session

FIXDIR:"/tmp/di_reporter_k4unit_fixture";

/ a private module function or variable, for white-box tests
mpriv:{[f] get ` sv `.m.di.0torq.0proc.0reporter,f};
setpriv:{[f;v] (` sv `.m.di.0torq.0proc.0reporter,f) set v;};

/ capturing logger
calls:([]lvl:`symbol$();ctx:`symbol$();msg:());
resetcalls:{[] `calls set 0#calls;};
mocklogfn:{[lvl;ctx;msg] `calls insert (lvl;ctx;msg);};
logged:{[l;pat] 0<count select from calls where lvl=l,msg like pat};

/ mock timer: records addjob and deletejobs calls without scheduling
scheduled:([]id:`symbol$();func:();params:();period:`timespan$();mode:`short$();opts:());
mockaddjob:{[id;f;p;period;mode;opts] `scheduled insert (id;f;p;period;`short$mode;opts);};
deleted:`symbol$();
mockdeletejobs:{[ids] `deleted set deleted,ids;};
job:{[jid] exec from scheduled where id=jid};

/ mock servers: records the connections each startup asked for; gethandlebytype picks the first live row
startups:();
mockstartup:{[config] `startups set startups,enlist config`connections;};
mockgethandle:{[pt;sel] exec first w from .servers.SERVERS where proctype=pt,not null w};

mocklog:{[] `info`warn`error!(mocklogfn[`info;;];mocklogfn[`warn;;];mocklogfn[`error;;])};
mocktimer:{[] `addjob`deletejobs`enablejobs`disablejobs`getactivejobs!(mockaddjob;mockdeletejobs;{[x]};{[x]};{[]})};
mockservers:{[] `startup`getservers`gethandlebytype`waitfortype!(mockstartup;{[x]};mockgethandle;{[x;y;z]})};
mockdeps:{[] `log`timer`servers!(mocklog[];mocktimer[];mockservers[])};
without:{[k] k _ mockdeps[]};
/ 1b if init with these deps signals an error matching pat
initerr:{[d;pat] @[{rep[`init][basecfg[];x];0b};d;{[p;e] e like p}[pat]]};

/ the server table di.torq.servers keeps
.servers.SERVERS:([]procname:`symbol$();proctype:`symbol$();hpup:`symbol$();w:`int$());
addserver:{[pn;pt;h] `.servers.SERVERS insert (pn;pt;`;h);};

/ a result handler named in the csv; records every result dictionary
captured:();
capture:{[d] `captured set captured,enlist d;};
lastcaptured:{[] last captured};

/ an optional writecustom hook, as TorQ allowed
customs:();

/ --- fixture csv ---------------------------------------------------------------------------------

HDR:"name|query|resulthandler|gateway|joinfunction|proctype|procname|start|end|period|timeoutinterval|daysofweek";
ALLDAYS:"0 1 2 3 4 5 6";
/ a day of week that is not today, in TorQ's date mod 7 numbering
NOTTODAY:string (.z.d+1) mod 7;

csvrows:{[] (HDR;
  "peerq|count trade|capture||raze|peer|peer1|00:00|23:59|00:05|0D00:00:30|",ALLDAYS;
  "gwq|count trade|capture|gateway|raze|peer||00:00|23:59|00:10|0W|",ALLDAYS;
  "once|1+1|capture||raze|peer|peer1|23:59|23:59|00:00|0D00:01|",ALLDAYS;
  "notoday|1+1|capture||raze|peer|peer1|00:00|23:59|00:05|0D00:01|",NOTTODAY;
  "errq|1+`a|capture||raze|peer|peer1|00:00|23:59|00:05|0D00:01|",NOTTODAY;
  "slowq|system \"sleep 1\";1|capture||raze|peer|peer1|00:00|23:59|00:05|0D00:00:00.2|",NOTTODAY;
  "nosuch|1|capture||raze|nosuch||00:00|23:59|00:05|0D00:01|",NOTTODAY;
  "deadq|1|capture||raze|dead|dead1|00:00|23:59|00:05|0D00:01|",NOTTODAY;
  "nohandler|1|nosuchhandler||raze|peer|peer1|00:00|23:59|00:05|0D00:01|",NOTTODAY)};

writefile:{[f;rows] system "mkdir -p ",FIXDIR; (`$":",FIXDIR,"/",f) 0: rows;};
writecsv:{[] writefile["reporter.csv";csvrows[]];};
basecfg:{[] enlist[`inputcsv]!enlist FIXDIR,"/reporter.csv"};

/ bad csvs for the loader's checks
badcsv:{[f;row] writefile[f;(HDR;row)]; FIXDIR,"/",f};
loaderr:{[f;row;pat] 1b~@[mpriv[`csvloader];badcsv[f;row];{[p;e] e like p}[pat]]};
/ the error loading a csv of these rows, "" if it loads
csverr:{[f;rows] writefile[f;enlist[HDR],rows]; @[{mpriv[`csvloader] x;""};FIXDIR,"/",f;{x}]};

/ the fields send takes, from a reports row
sendargs:{[nm] value exec first name,first query,first proctype,first procname,first timeoutinterval,first gateway from reports where name=nm};
sendreport:{[nm] mpriv[`send] . sendargs nm};
statusof:{[nm] exec last stage from querystatus where name=nm};
lastqid:{[nm] exec last queryid from querystatus where name=nm};
logsof:{[nm] exec message from querylogs where queryid=lastqid nm};

/ settings from the shipped settings file, parsed the way di.torq.config does
shippeddefaults:{[]
  cc:use`di.torq.config;
  (cc`init)[enlist[`log]!enlist mocklog[]];
  (cc`parsefile)["di/torq/settings/reporter.q"]
  };

/ a scheduled start on the period grid at the next slot from when it was scheduled (10s slack for the suite)
onnextslot:{[sa;p] (.z.p<sa+0D00:00:10) and (sa<=.z.p+p) and 0=(`long$sa-`timestamp$.z.d) mod `long$p};

/ --- real peers: a target with a trade table, and a gateway with a fake .gw.asyncexecjpt ---------

QBIN:first system "readlink -f /proc/",(string .z.i),"/exe";
isfree:{[p] not @[{hclose hopen x;1b};(`$":localhost:",string p;100);0b]};
pickport:{[start] first (start+til 500) where isfree each start+til 500};
waitlisten:{[p] d:.z.p+0D00:00:03; while[(.z.p<d) and isfree p; system "sleep 0.05"]; not isfree p};

/ replies as di.asyncdispatch does: postback,query,result, with the join applied to one result per type
GWSRC:(
  "trade:([]sym:`a`b`c)";
  ".gw.asyncexecjpt:{[q;s;j;p;t] (neg .z.w) p,(enlist q),enlist j (count s)#enlist value q}");

spawn:{[nm;src]
  system "mkdir -p ",FIXDIR;
  f:FIXDIR,"/",(string nm),".q";
  (`$":",f) 0: src;
  p:pickport 30000+`int$(.z.i+100*`long$nm=`gw) mod 20000;
  system QBIN," ",f," -p ",(string p)," -q </dev/null >/dev/null 2>&1 &";
  if[not waitlisten p;'"test: ",(string nm)," failed to listen"];
  hopen (`$":localhost:",string p;2000)
  };

PH:0Ni;
GH:0Ni;
spawnpeers:{[]
  `PH set spawn[`peer;enlist "trade:([]sym:`a`b`c)"];
  `GH set spawn[`gw;GWSRC];
  addserver[`peer1;`peer;PH];
  addserver[`gw1;`gateway;GH];
  addserver[`dead1;`dead;0Ni];
  };

/ a sync round trip, so a peer's async postback is processed before this returns
flush:{[h] h"::";};

teardown:{[] {if[not null x;@[{(neg x)"exit 0";(neg x)[]};x;()]]} each (PH;GH); system "sleep 0.2"; system "rm -rf ",FIXDIR;};

/ --- the exit path: a process whose csv is missing must exit, as TorQ's ---------------------------

exitsrc:{[file] (
  "rep:use`di.torq.proc.reporter";
  "lg:`info`warn`error!3#{[c;m]}";
  "tm:`addjob`deletejobs`enablejobs`disablejobs`getactivejobs!({[a;b;c;d;e;f]};{[x]};{[x]};{[x]};{[]})";
  "sv0:`startup`getservers`gethandlebytype`waitfortype!({[x]};{[x]};{[x;y]};{[x;y;z]})";
  "rep.init[enlist[`inputcsv]!enlist \"",file,"\";`log`timer`servers!(lg;tm;sv0)]";
  "(`$\":",FIXDIR,"/alive\") 0: enlist \"alive\"";
  "exit 1")};

/ 1b if a process initialised with csv is still running after init
aliveafterinit:{[file]
  @[hdel;`$":",FIXDIR,"/alive";()];
  writefile["exit.q";exitsrc file];
  @[system;"QPATH=",(first system "pwd")," timeout 20 ",QBIN," ",FIXDIR,"/exit.q -q </dev/null >/dev/null 2>&1";()];
  not ()~key `$":",FIXDIR,"/alive"
  };

/ --- handler fixtures ------------------------------------------------------------------------------

/ a result dictionary as postback passes to a handler
resultdict:{[nm;res] `queryid`time`name`procname`proctype`result!(0j;.z.p;nm;`peer1;`peer;res)};

/ files written under FIXDIR matching a pattern
filesmatching:{[pat] f where (string f:key `$":",FIXDIR) like pat};

/ .ps.publish stub
pubs:();
.ps.publish:{[t;x] `pubs set pubs,enlist (t;x);};
