/ mocks for di.torq.proc.gateway's tests: the four injected deps are mocked; di.serverselect, di.asyncdispatch and di.dataaccess are real

/ --- log ---
calls:([]lvl:`symbol$();ctx:`symbol$();msg:())
resetcalls:{[] `calls set ([]lvl:`symbol$();ctx:`symbol$();msg:()); }
mocklogfn:{[lvl;ctx;msg] `calls insert (lvl;ctx;msg); }
mocklog:{[] `info`warn`error!(mocklogfn[`info;;];mocklogfn[`warn;;];mocklogfn[`error;;])}

/ --- timer / handlers: record the registration and do nothing ---
jobs:`symbol$()
mockaddjob:{[i;f;p;pe;m;o] `jobs set jobs,i; }
mocktimer:{[] `addjob`deletejobs`enablejobs`disablejobs`getactivejobs!(mockaddjob;{[x]};{[x]};{[x]};{[]()})}
mockhandlers:{[] `register`remove`list!({[e;n;nm;p;f]};{[e;n]};{[e]()})}

/ --- servers ---
/ BACKENDS is what di.torq.servers reports as connected; tests edit it to bring a backend up
BACKENDS:([]w:`int$();proctype:`symbol$();procname:`symbol$();hpup:`symbol$();attributes:())
setbackends:{[t] `BACKENDS set t; }

/ only the hdb is up - the state the gateway starts in
hdbonly:{[] setbackends ([]w:enlist 7i;proctype:enlist`hdb;procname:enlist`hdb;hpup:enlist`:localhost:5302;attributes:enlist()!()); }

/ the rdb has since connected - what di.torq.servers' retry leaves behind
hdbandrdb:{[] setbackends ([]w:7 10i;proctype:`hdb`rdb;procname:`hdb`rdb1;hpup:`:localhost:5302`:localhost:5304;attributes:2#enlist()!()); }

mockgetservers:{[pt] select from BACKENDS where proctype=pt}
mockservers:{[] `startup`getservers`gethandlebytype`waitfortype!({[c]};mockgetservers;{[pt;sel] 0Ni};{[pt;t;p] 1b})}

mockdeps:{[] `log`timer`handlers`servers!(mocklog[];mocktimer[];mockhandlers[];mockservers[])}

/ --- kxdash: a handlers mock that records each registration as (event;phase;name) ---
hregs:([]event:`symbol$();phase:`symbol$();name:`symbol$())
rechandlers:{[] `register`remove`list!({[e;p;n;pri;f] `hregs insert (e;p;n);};{[e;p;n]};{[e]([]phase:`symbol$())})}
recdeps:{[] `log`timer`handlers`servers!(mocklog[];mocktimer[];rechandlers[];mockservers[])}
zpsregs:{[] select from hregs where event=`.z.ps}

cfg:{[] (enlist`backendtypes)!enlist `rdb`hdb}

/ the gateway's getdata partitions, and what they are when no backend advertises a partition: rdb today, hdb before
gwparts:{[] .m.di.0torq.0proc.0gateway.partitions};
todayparts:{[] ([]servertype:`rdb`hdb;coverfrom:(`timestamp$.z.d;-0Wp);coverto:(0Wp;-1+`timestamp$.z.d))};

/ di.serverselect's routing table, read from its private namespace
routable:{[] exec distinct servertype from .m.di.0serverselect.servers where active}

/ 1b once the gateway has replaced di.torq.servers' no-op .servers.connectcustom
hookinstalled:{[] @[{100h=type value x};`.servers.connectcustom;{[e] 0b}]}

/ a backend connects late on handle w with attributes att
addbackend:{[w;pt;pn;att] setbackends BACKENDS,([]w:enlist w;proctype:enlist pt;procname:enlist pn;hpup:enlist`:localhost:5306;attributes:enlist att); }
/ whether the gateway warned that type t advertises no partition
warnednopart:{[t] 0<count select from calls where lvl=`warn,msg like "*advertise no partition*",0<count each msg ss\:string t}

rollbackends:{[hd;rd]
  / the registered hdb (handle 7) and rdb (10) advertise partitions hd and rd; the other backends are gone
  setbackends select from BACKENDS where w in 7 10i;
  {.m.di.0serverselect.setserveractive[x;0b]} each 12 13 14i;
  .m.di.0serverselect.setattributes'[7 10i;{(enlist`partition)!enlist x} each (hd;rd)];
  };

/ the hdb's (handle 7) and the rdb's (10) attributes with tables and their columns; quote's columns are the hdb's alone
SCHEMAATT:(`partition`tables`schema!(enlist .z.d-1;`trade`quote;`trade`quote!(`date`time`sym`price;`time`bid));
  `partition`tables`schema!(enlist .z.d;`trade`r;enlist[`trade]!enlist`time`sym`price`size))
gwschemas:{[] .m.di.0torq.0proc.0gateway.advertisedschemas[]}
/ whether the gateway logged a warning matching s
warnedwith:{[s] 0<count select from calls where lvl=`warn,msg like s}

/ fire the hook exactly as di.torq.servers' retryrows does - with the connected rows
fireconnectcustom:{[] (value `.servers.connectcustom) BACKENDS; }

/ --- reload gate against a real gateway process: two backends that count the async messages they are sent ---
GWDIR:"/tmp/di_gw_k4unit_",string .z.i;
GWQ:first system "readlink -f /proc/",(string .z.i),"/exe";
GWREPLIES:();
/ wait up to 5 seconds for p[] to be true
gwuntil:{[p] {[p;x] system "sleep 0.05"; x+1}[p]/[{[p;x] (x<100) and not p[]}[p];0];};
/ wait up to 5 seconds for file f to appear
gwwait:{[f] gwuntil {[f;x] not ()~key f}[f]};
/ start a q on an OS-assigned port (-p 0W); wait for its <name>.port file and return the port
gwspawn:{[script;name]
  pf:GWDIR,"/",name,".port";
  system GWQ," ",GWDIR,"/",script," -p 0W -q </dev/null >",GWDIR,"/",name,".log 2>&1 &";
  gwwait hsym`$pf;
  if[()~key hsym`$pf;'"test: ",name," did not start (see ",GWDIR,"/",name,".log)"];
  "J"$first read0 hsym`$pf};
/ the port and identity line each spawned q writes once it is listening
gwportline:{[name] "(hsym`$\"",GWDIR,"/",name,".port\") 0: enlist string system\"p\"; GWNAME:`",name,";"};
/ a backend's script: a trade table, a count of the async messages it is sent, its port line, and its
/ .proc.getattributes, set from ATT so tests can change it: rdb1 holds today and hdb1 yesterday
gwbackend:{[name]
  ("trade:([]date:2#.z.d-1 0;time:`timestamp$.z.d-1 0;sym:`a`b;price:1 2f);";"SENT:0; .z.ps:{`SENT set SENT+1; value x};";
    "ATT:`partition`tables!(enlist .z.d-",$[name~"rdb1";"0";"1"],";enlist`trade); .proc.getattributes:{ATT};";gwportline name)
  };
startgwfixture:{[]
  system "rm -rf ",GWDIR; system "mkdir -p ",GWDIR;
  {(hsym`$GWDIR,"/",x,".q") 0: gwbackend x} each ("rdb1";"hdb1");
  bp:gwspawn'[("rdb1.q";"hdb1.q");("rdb1";"hdb1")];
  (hsym`$GWDIR,"/process.csv") 0: ("host,port,proctype,procname";"localhost,",(string bp 0),",rdb,rdb1";"localhost,",(string bp 1),",hdb,hdb1");
  (hsym`$GWDIR,"/gw.q") 0: (
    "lg:`info`warn`error!3#enlist {[c;m]};";
    "tm:use`di.timer; tm.init enlist[`log]!enlist lg;";
    "td:`addjob`deletejobs`enablejobs`disablejobs`getactivejobs!(tm.addjob.custom;tm.deletejobs;tm.enablejobs;tm.disablejobs;tm.getactivejobs);";
    "hz:use`di.torq.handlers; hz.init enlist[`log]!enlist lg; hd:`register`remove`list!(hz.register;hz.remove;hz.list);";
    "svc:use`di.torq.servers; svc.init[`log`timer`handlers`proctype`procname`processcsv`connections`discoveryregister`connectionsfromdiscovery!(lg;td;hd;`gateway;`gateway1;\"",GWDIR,"/process.csv\";`rdb`hdb;0b;0b)];";
    "gw:use`di.torq.proc.gateway; gw.init[`backendtypes`synccallsallowed`kxdash!(`rdb`hdb;1b;1b);`log`timer`handlers`servers!(lg;td;hd;svc)];";
    gwportline "gw");
  gp:gwspawn["gw.q";"gw"];
  `GWPORT set gp;
  `GWH set hopen `$":localhost:",string gp;
  `GWBH set {hopen `$":localhost:",string x} each bp;
  / the listeners are the processes this fixture spawned
  if[not (`gw`rdb1`hdb1)~{x"GWNAME"} each GWH,GWBH;'"test: a port answered for a process this fixture did not spawn"];
  .z.ps:{`GWREPLIES set GWREPLIES,enlist x};
  };
/ send one async message to the gateway; returns the replies and what each backend (rdb;hdb) was sent
gwask:{[m]
  {x"SENT:0"} each GWBH;
  neg[GWH] m; neg[GWH][];
  system "sleep 1"; GWH"1";
  r:GWREPLIES; `GWREPLIES set ();
  `replies`sent!(r;{x"SENT"} each GWBH)};
/ a getdata dict for the trade table over the given start and end, with extra options joined on
gwdict:{[st;et;o] (`tablename`starttime`endtime!(`trade;st;et)),o};
/ one getdata call with the given dict
gwget:{[d] gwask (`.gw.getdata;d)};
/ a getdata spanning yesterday and today (an rdb and an hdb shard)
gwgetdata:{[] gwget gwdict[`timestamp$.z.d-1;.z.p;()!()]};
/ the partitions as built on the gateway
gwpartitions:{[] GWH".m.di.0torq.0proc.0gateway.partitions"};
/ set a fixture backend's advertised partition, then run the wdb's eod reload so the gateway reads it again
gwadvertise:{[b;d] GWBH[b]({ATT[`partition]::x};d); GWH".gw.reload[`reloadstart]"; GWH".gw.reload[`reloadend]";};
/ a getdata over the given day
gwgetday:{[d] gwget gwdict[`timestamp$d;-1+`timestamp$d+1;()!()]};
/ a getdata over today only (the rdb partition alone)
gwgetdatatoday:{[] gwget gwdict[`timestamp$.z.d;.z.p;()!()]};
/ asyncexec to the given server types
gwasync:{[t] gwask (`.gw.asyncexec;"count trade";t)};
/ asyncexec routed by an attribute dict for the trade table on the given dates
gwattr:{[d] gwasync `partition`tables!(d;enlist`trade)};
/ one synchronous call to the gateway; an error comes back as (`err;text). Returns the result and what each backend (rdb;hdb) was sent
gwsync:{[m]
  {x"SENT:0"} each GWBH;
  r:@[GWH;m;{(`err;x)}];
  `res`sent!(r;{x"SENT"} each GWBH)};
/ queries the gateway is holding: held getdata plus unanswered queued queries
gwpending:{[] GWH"(count .m.di.0torq.0proc.0gateway.held)+exec count i from .m.di.0asyncdispatch.queryqueue where null returntime"};
/ sync call from a background q client, so a held call doesn't block the tests; waits until the gateway holds it; see gwbgresult
gwsyncbg:{[name;m]
  n:gwpending[];
  (hsym`$GWDIR,"/",name,".q") 0:
    ("h:hopen ",(string GWPORT),";";"r:@[h;",(-3!m),";{(`err;x)}];";"(hsym`$\"",GWDIR,"/",name,".res\") set r;";"exit 0;");
  system GWQ," ",GWDIR,"/",name,".q -q </dev/null >",GWDIR,"/",name,".log 2>&1 &";
  gwuntil {[n;x] n<gwpending[]}[n];
  };
gwbgresult:{[name] gwwait f:hsym`$GWDIR,"/",name,".res"; get f};
/ a getdata from a second connection that closes while the gateway holds it
gwgetclose:{[d] h:hopen GWPORT; neg[h](`.gw.getdata;d); h""; hclose h; system "sleep 0.2";};
/ the gateway's partitions as they are just after midnight: the rdb still holds yesterday
gwaftermidnight:{[]
  GWH".m.di.0torq.0proc.0gateway.partitions:([]servertype:`rdb`hdb;coverfrom:(`timestamp$.z.d-1;-0Wp);coverto:(0Wp;-1+`timestamp$.z.d-1))";
  };
/ --- KX Dashboards through the fixture gateway (kxdash is on there) ---
dashfn:{[f;w;r;x;u]
  / the dashboard's own function: replies to the caller with its query's result, or the error; self-contained, as it is sent
  neg[.z.w] @[{[f;w;r;x] (`.dash.rcv_msg;w;last value f;r;value x 1)}[f;w;r];x;{[w;r;e] (`.dash.snd_err;w;r;e)}[w;r]];
  };
/ a message in the KX Dashboards format: (fn;f;w;r;(limit;query);user), where last value f is the o id `o1
dashmsg:{[w;r;limit;qstr] (dashfn;{[a;b]}[`o1];w;r;(limit;qstr);`user)};
/ a .kxdash.dashexec query string for query q, servertypes s and the join written as a string j
dq:{[q;s;j] ".kxdash.dashexec[",(-3!q),";",(-3!s),";",j,"]"};
/ send query string q to the gateway as a dashboard with ids w=5i, r=7i and row limit 100
gwdash:{[q] gwask dashmsg[5i;7i;100;q]};
/ --- kxdash unit tests: messages and replies, read against the gateway's private namespace ---
gp:{[] .m.di.0torq.0proc.0gateway};
/ a dashexec query string, a dashboard message for it, and the connection test, which runs the dashboard's own function
dashq:".kxdash.dashexec[\"select from trade\";`rdb`hdb;raze]";
qmsg:{[] dashmsg[5i;7i;100;dashq]};
connmsg:{[] dashmsg[5i;7i;100;"1+1"]};
/ async messages that are not dashboard queries, including near misses
others:{[] ((`.gw.addserverresult;1;2);"a+b";();({[a;b] a+b};1;2);(dashfn;1);(dashfn;1;2;3;4;5))};
/ dashexec as the query string calls it
rundash:{[] .kxdash.dashexec["select from trade";`rdb`hdb;raze]};
/ a tagged reply, as asyncdispatch formats it, with the given row limit and result
tagged:{[lim;res] (`.kxdash.tag;`o`w`r`limit!(`o1;5i;7i;lim);"q";res)};
trades:([]sym:`a`b`c;px:1 2 3f);
err:"error: boom";
stopgwfixture:{[]
  {@[{neg[x]"exit 0";neg[x][]};x;()]} each GWH,GWBH;
  system "sleep 0.3"; system "rm -rf ",GWDIR;
  };


/ the gateway's post-init hook, which di.torq calls as .gateway.run[] once everything has loaded
runhook:{[] (value `.gateway.run)[]}
warned:{[] 0<count select from calls where lvl=`warn,msg like "*NOT checked at this gateway*"}

/ config with permissioned set, for the warning test
cfgwith2:{[] `backendtypes`permissioned!(`rdb`hdb;1b)}
