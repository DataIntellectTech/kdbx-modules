/ mock dependencies and fixture helpers for test.csv, loaded from the repo root; init runs once per process, so run in its own q session

/ a private module function or variable, for white-box tests
mpriv:{[f] get ` sv `.m.di.0torq.0proc.0setter,f};

setpriv:{[f;v] (` sv `.m.di.0torq.0proc.0setter,f) set v;};

/ capturing logger
calls:([]lvl:`symbol$();ctx:`symbol$();msg:());
resetcalls:{[] `calls set 0#calls;};
mocklogfn:{[lvl;ctx;msg] `calls insert (lvl;ctx;msg);};
logged:{[l;pat] 0<count select from calls where lvl=l,msg like pat};

mocklog:{[] `info`warn`error!(mocklogfn[`info;;];mocklogfn[`warn;;];mocklogfn[`error;;])};

/ the timer dep records each addjob call; the servers dep records each startup config and each gethandlebytype call
/ and returns GH, the handle of the peer gateway
timercalls:([]id:`symbol$();func:();params:();period:`timespan$();mode:`short$();opts:());
startupcalls:();
gwcalls:();
GH:0Ni;
mockaddjob:{[id;f;p;period;mode;opts] `timercalls insert (id;f;p;period;mode;opts);};
mockstartup:{[c] `startupcalls set startupcalls,enlist c;};
mockgethandle:{[pt;sel] `gwcalls set gwcalls,enlist (pt;sel); GH};
mocktimer:{[] enlist[`addjob]!enlist mockaddjob};
mockservers:{[] `startup`gethandlebytype!(mockstartup;mockgethandle)};
mockdeps:{[] `log`timer`servers!(mocklog[];mocktimer[];mockservers[])};
without:{[k] k _ mockdeps[]};

/ deps whose servers startup signals an error
failingdeps:{[] @[mockdeps[];`servers;:;`startup`gethandlebytype!({[c]'"startup failed"};mockgethandle)]};

/ forget the recorded timer and startup calls
resetsetup:{[] `timercalls set 0#timercalls; `startupcalls set ();};

/ delete the root names init publishes, and 1b if each is published again as the module function
clearroots:{[] ![`.anycache.setter;();0b;mpriv`rootapi]};
rootsset:{[] all {(get ` sv `.anycache.setter,x)~mpriv x} each mpriv`rootapi};

/ the anycache setting, with the values of TorQ's tests/setter/cacheconfig.json
CACHEROOT:"/tmp/di_setter_k4unit";
SECTION:`cachename`asyncprocessname`cacherootdir`componentcaches!("myfirstcache";"asynccache";CACHEROOT;
  `cache1`cache2!(`datasource`staticmode!("rdb";"select by sym from trade");`datasource`staticmode!("rdb";"select by sym from quote")));

/ the settings dict di.torq passes: the section, a static-mode interval and the process name, then any other keys
withsection:{[s] `anycache`procname`interval!(s;`setter1;"0D00:30:00")};
basecfg:{[] withsection SECTION};

/ 1b if init with this config and deps signals an error matching pat
initerr:{[c;d;pat] .[{[c;d] setter[`init][c;d];0b};(c;d);{[p;e] e like p}[pat]]};

/ 1b if init names the section key k when it is missing
missingerr:{[k] initerr[withsection k _ SECTION;mockdeps[];"*missing key(s): ",(string k),"*"]};

/ run init again from a clean registered flag and clean timer and startup records, with the given config
reinit:{[c] setpriv[`registered;0b]; resetsetup[]; setter[`init][c;mockdeps[]];};

/ settings from the shipped settings file, parsed the way di.torq.config does
shippeddefaults:{[]
  cc:use`di.torq.config;
  (cc`init)[enlist[`log]!enlist mocklog[]];
  (cc`parsefile)["di/torq/settings/setter.q"]
  };

/ --- fixture build tree ----------------------------------------------------------------------

/ three hourly builds of myfirstcache in TorQ's folder naming: 0 and 1 are complete, 2 has started and not finished
BT:2026.01.01D09:00:00.000000000+0D01*0 1 2;
BN:`$"myfirstcache_",/:string BT;
CACHEFOLDER:hsym `$CACHEROOT,"/myfirstcache";
buildpath:{[i] ` sv CACHEFOLDER,BN i};

/ cache1 is keyed, as select by sym writes it; cache2 is a plain table
C1:([sym:`a`b] px:1 2f);
C1B:([sym:`a`b] px:5 6f);
C2:([]sym:`a`b`c;px:3 4 5f);
tok:{[i;stage;t] (` sv (buildpath i),stage) set t;};
comp:{[i;c;d] (` sv (buildpath i),c,`data) set d;};
buildfixture:{[]
  system "rm -rf ",CACHEROOT;
  / a folder that is not a build of this cache
  (` sv CACHEFOLDER,`other_x,`f) set 1;
  tok[0;`start;BT 0]; tok[0;`end;BT[0]+0D00:00:30]; comp[0;`cache1;C1];
  tok[1;`start;BT 1]; tok[1;`end;BT[1]+0D00:00:30]; comp[1;`cache1;C1B]; comp[1;`cache2;C2];
  tok[2;`start;BT 2]; comp[2;`cache1;C1];
  / a second cache with one started build and no completed one
  (` sv (hsym `$CACHEROOT,"/partialcache"),`partialcache_2026.01.01D09:00:00.000000000,`start) set 2026.01.01D09:00:00.000000000;
  };

/ remove everything the tests wrote
teardown:{[] system "rm -rf ",CACHEROOT;};

/ --- request queries -------------------------------------------------------------------------

/ today as the module sees it, from its di.eodtime
today:{[] (mpriv[`eod]`getday) .z.p};

/ a request query whose where clause is w
reqq:{[w] "select by sym from trade where ",w};

/ checkdates on query q for component cache1, with a clean log
chk:{[q] resetcalls[]; mpriv[`checkdates][`cache1;q]};

/ query q is accepted and nothing is logged
accepts:{[q] ok:chk q; ok and 0=count calls};

/ query q is rejected and the log has TorQ's message for cache1 ending in tail
rejects:{[q;tail] ok:chk q; (not ok) and logged[`error;"query for component cache cache1 ",tail]};

/ --- completecache and flush fixtures --------------------------------------------------------

/ capture the shell commands completecache runs instead of running them, and force the platform; release undoes both
cmds:();
mockshell:{[c] `cmds set cmds,enlist c; ()};
capture:{[win]
  `SH0 set mpriv`shell;
  `OS0 set mpriv`os;
  `cmds set ();
  setpriv[`shell;mockshell];
  setpriv[`os;(mpriv`os),enlist[`iswindows]!enlist win];
  };
release:{[] setpriv[`shell;SH0]; setpriv[`os;OS0];};

/ the commands completecache runs on Windows to replace the myfirstcache junction with one on build 2
wincmds:{[]
  lk:CACHEROOT,"/myfirstcache/myfirstcache";
  tg:CACHEROOT,"/myfirstcache/",string BN 2;
  ("cmd /c if exist \"",lk,"\" rmdir \"",lk,"\"";"cmd /c mklink /J \"",lk,"\" \"",tg,"\"")
  };

/ the build fixture, with the myfirstcache link on build 1 and a cache request
staticfixture:{[]
  buildfixture[];
  system "ln -sfn ",(string BN 1)," ",CACHEROOT,"/myfirstcache/myfirstcache";
  (` sv CACHEFOLDER,`asynccache_2026.01.01D09:30:00.000000000,`args) set 1;
  };

/ four builds and four cache requests, oldest first
RT:2026.01.01D09:00:00.000000000+0D01*til 4;
RBN:`$"myfirstcache_",/:string RT;
RAN:`$"asynccache_",/:string RT;
requestfixture:{[]
  system "rm -rf ",CACHEROOT;
  {(` sv CACHEFOLDER,x,`start) set y}'[RBN;RT];
  {(` sv CACHEFOLDER,x,`args) set 1}each RAN;
  };

/ five entries of the main cache folder, 0 to 4; the age of 0, 2 and 3 is over a day: 0 by its end token, 2 by its start token, 3 by its name
/ 1 has a recent end token under an old name and 4 has a recent name; the paths are kept in AGEP
agefixture:{[]
  system "rm -rf ",CACHEROOT;
  o:.z.P-0D30;
  n:.z.P-0D01;
  put:{[s;stage;t] d:` sv CACHEFOLDER,`$"myfirstcache_",string s; (` sv d,stage) set t; d};
  `AGEP set (put[2026.01.01D01:00:00.000000000;`end;o];put[2026.01.01D02:00:00.000000000;`end;n];
    put[2026.01.01D03:00:00.000000000;`start;o];put[o;`f;1];put[n;`f;1]);
  };

/ three builds whose folders were last modified ages minutes ago, one number of minutes for each build
agedbuilds:{[ages]
  system "rm -rf ",CACHEROOT;
  {tok[x;`start;BT x]; system "touch -d \"",(string y)," minutes ago\" ",1_string buildpath x}'[0 1 2;ages];
  };

/ --- build selection fixtures ----------------------------------------------------------------

/ the path of a build of myfirstcache that started at t
stamppath:{[t] ` sv CACHEFOLDER,`$"myfirstcache_",string t};

/ getlatestcache with one existing build that started at t
getlatest:{[t] mpriv[`getlatestcache][enlist stamppath t;"myfirstcache";stamppath t]};

/ a build that started ago ago, with an end token in each component cache in done; returns its path
agebuild:{[ago;done]
  d:stamppath t:.z.P-ago;
  (` sv d,`start) set t;
  {(` sv x,y,`end) set .z.P}[d] each done;
  d
  };

/ a cache request folder that started ago ago, with args as its args file; returns its path
reqargs:{[ago;args]
  d:` sv CACHEFOLDER,`$"asynccache_",string .z.P-ago;
  (` sv d,`args) set args;
  d
  };

/ a new component cache folder, cache1, holding a marker file; returns its path
mkcp:{[] p:` sv (stamppath .z.P),`cache1; (` sv p,`marker) set 1; p};

/ the args of a cache request for the trade by sym on date d
dq:{[d] enlist[`query]!enlist "select by sym from trade where date = ",string d};

/ --- gateway peer ----------------------------------------------------------------------------

PEERDIR:"/tmp/di_setter_k4unit_peer";
QBIN:first system "readlink -f /proc/",(string .z.i),"/exe";
isfree:{[p] not @[{hclose hopen x;1b};(`$":localhost:",string p;100);0b]};
pickport:{[start] first (start+til 500) where isfree each start+til 500};
waitlisten:{[p] d:.z.p+0D00:00:03; while[(.z.p<d) and isfree p; system "sleep 0.05"]; not isfree p};

/ the tables the peer serves, and a gateway that answers .gw.asyncexecjpt as TorQ's does:
/ the joined result goes back to the caller, and an error goes back as a string with TorQ's "error: " prefix
TRADE:([]date:(`date$.z.p-1D;`date$.z.p);sym:`AAPL`GOOG;px:1 2f);
BIGTBL:([]sym:1000#`a`b;px:`float$til 1000);
GWSRC:(
  "trade:([]date:(`date$.z.p-1D;`date$.z.p);sym:`AAPL`GOOG;px:1 2f)";
  "big:([]sym:1000#`a`b;px:`float$til 1000)";
  ".gw.asyncexecjpt:{[q;s;j;p;t] r:@[{(0b;value x)};q;{(1b;\"error: \",x)}]; (neg .z.w) $[r 0;r 1;j (count s)#enlist r 1]}");

spawnpeer:{[]
  system "mkdir -p ",PEERDIR;
  f:PEERDIR,"/gw.q";
  (`$":",f) 0: GWSRC;
  p:pickport 30000+`int$.z.i mod 20000;
  system QBIN," ",f," -p ",(string p)," -q </dev/null >/dev/null 2>&1 &";
  if[not waitlisten p;'"test: gateway peer failed to listen"];
  `GH set hopen (`$":localhost:",string p;2000);
  };

peerdown:{[] if[not null GH;@[{(neg x)"exit 0";(neg x)[]};GH;()]]; system "sleep 0.2"; system "rm -rf ",PEERDIR;};

/ TorQ's limitquery, verbatim from setter.q:30 - one long line on purpose, to compare with the module's joined pieces
TORQLIMITQUERY:"{[query;maxrows;maxmb] result:value query; if[maxrows<count result; '\"result has \",(string count result),\" rows, over the maxrows of \",string maxrows]; if[maxmb<sizemb:(-22!result)%1024*1024; '\"result is \",(string sizemb),\" MB, over the maxresultmb of \",string maxmb]; result}";

/ a config whose one component cache, cache1, has these data sources and static query
withcomp:{[ds;q] withsection @[SECTION;`componentcaches;:;(enlist`cache1)!enlist `datasource`staticmode!(ds;q)]};

/ --- detectandwritecache fixtures ------------------------------------------------------------

/ a config with two component caches on the rdb, cache1 and cache2, with these static queries
twocomp:{[q1;q2] withsection @[SECTION;`componentcaches;:;`cache1`cache2!(`datasource`staticmode!("rdb";q1);`datasource`staticmode!("rdb";q2))]};

/ the path of the first main cache build in the cache folder
thebuild:{[] ` sv CACHEFOLDER,first (key CACHEFOLDER) where (key CACHEFOLDER) like "myfirstcache_*"};

/ where the myfirstcache link points
linktarget:{[] first system "readlink ",CACHEROOT,"/myfirstcache/myfirstcache"};

/ --- short names for what the rows of test.csv repeat ----------------------------------------

/ setup
clearroot:{[] system "rm -rf ",CACHEROOT};
asrequest:{[c] (`interval _ c),enlist[`mode]!enlist "request"};
goodcomps:{[] twocomp["select by sym from trade";"select from trade"]};
failcomps:{[] twocomp["select by sym from trade";"select from nosuch"]};
withlimit:{[k;v] (withcomp["rdb";"select from trade"]),enlist[k]!enlist v};
mkgone:{[] g:hsym `$CACHEROOT,"/gone"; (` sv g,`start) set 1; g};
tokdir:{[] hsym `$CACHEROOT,"/tokens"};
linkto:{[d] system "ln -sfn ",(string last ` vs d)," ",CACHEROOT,"/myfirstcache/myfirstcache"};
badhandle:{[] `H0 set GH; `GH set 0Ni};
goodhandle:{[] `GH set H0};
fakeunfinished:{[] `UF0 set mpriv`unfinishedcaches; setpriv[`unfinishedcaches;{[b] enlist `:/x/cacheZ}]};
restoreunfinished:{[] setpriv[`unfinishedcaches;UF0]};

/ build cache1 into a fresh component cache folder cp, leaving the outcome in ok
build1:{[] `cp set mkcp[]; resetcalls[]; `ok set genwrite[cp;`]};

/ the private functions under test
readtok:{[d;s] mpriv[`readtoken][d;s]};
builds:{[] mpriv[`cachebuilds][]};
runwrite:{[] mpriv[`detectandwritecache][]};
genwrite:{[cp;a] mpriv[`generateandwritecache][cp;a]};
querygw:{[q;ts] mpriv[`querygateway][GH;q;ts]};
queryserver:{[t] mpriv[`queryservertype][GH;"select from trade where date = ",string today[]-1;t]};
reqtypes:{[w] mpriv[`requestservertypes] reqq w};
dropdate:{[w] mpriv[`dropdatefilter] reqq w};

/ errors from init: a config c with the mock deps, or the fixture config with deps changed by f at key k
cfgerr:{[c;pat] initerr[c;mockdeps[];pat]};
baddep:{[k;f;pat] initerr[basecfg[];@[mockdeps[];k;f];pat]};

/ the log line for a component cache c whose query failed on the gateway with text t
gwfailed:{[c;t] logged[`error;"query for component cache ",c," failed on the gateway: error: ",t]};

/ where clauses for the request queries
dateeq:{[d] "date = ",string d};
datein:{[ds] "date in "," " sv string ds};
datewithin:{[ds] "date within "," " sv string ds};
datesym:{[] (dateeq today[]),", sym = `AAPL"};

/ the same queries as functional selects on trade: the where clause is the list of constraints that ?[t;c;b;a] takes
fq:{[c] (?;`trade;c;0b;())};
fdateeq:{[d] enlist(=;`date;d)};
fdatein:{[ds] enlist(in;`date;ds)};
fdatewithin:{[ds] enlist(within;`date;ds)};
fdatesym:{[] ((=;`date;today[]);(=;`sym;enlist`AAPL))};

/ the state of the cache folder
ended:{[d] not null readtok[d;`end]};
buildcount:{[] count (key CACHEFOLDER) where (key CACHEFOLDER) like "myfirstcache_*"};
linked:{[b] (string last ` vs b)~linktarget[]};
hascomps:{[b;cs] all {all `start`end`data in key ` sv x,y}[b] each cs};

/ what a request-mode cache holds: today from the rdb with the date filter dropped and yesterday from the hdb
rdbrows:{[] `sym xkey select sym,px from TRADE};
hdbrows:{[] `sym xkey select sym,px from TRADE where date=today[]-1};

/ a request for one component cache as a functional select and as the equivalent qsql string, both a select by sym from trade
/ freq takes the list of constraints and sreq the where clause text
freq:{[c] enlist[`query]!enlist (?;`trade;c;(enlist`sym)!enlist`sym;())};
sreq:{[w] enlist[`query]!enlist reqq w};

/ the data of the two component caches of a build
bdata:{[b] get each (` sv b,`cache1`data;` sv b,`cache2`data)};

/ the size in MB of the two big results joined
bigmb:{[] string (-22!BIGTBL,BIGTBL)%1024*1024};

/ the settings read as numbers or timespans, and the names stored as strings
SETKEYS:`cachestokeep`maxrows`maxdatespan`querytimeout`maxresultmb`flushhours`interval;
NAMEKEYS:`cachename`asyncprocessname`cacherootdir`procname`isrequest;
EXPECTEDDEFAULTS:`mode`cachestokeep`maxresultmb`maxrows`querytimeout`maxdatespan`flushhours`connections`startupdeps`startupdepsleep`startupdepcycles!
  ("static";3;1024;10000000;0D00:01:00;7;24;`gateway`rdb;`gateway;1;3);
