/ fixture helpers for test.csv, loaded from the repo root; init runs once per process, so run in its own q session

/ a private module function or variable, for white-box tests
mpriv:{[f] get ` sv `.m.di.0torq.0proc.0setter,f};

setpriv:{[f;v] (` sv `.m.di.0torq.0proc.0setter,f) set v;};

/ capturing logger
calls:([]lvl:`symbol$();ctx:`symbol$();msg:());
resetcalls:{[] `calls set 0#calls;};
mocklogfn:{[lvl;ctx;msg] `calls insert (lvl;ctx;msg);};
logged:{[l;pat] 0<count select from calls where lvl=l,msg like pat};

mocklog:{[] `info`warn`error!(mocklogfn[`info;;];mocklogfn[`warn;;];mocklogfn[`error;;])};

/ the timer dep holds only its contract key; the servers dep records each gethandlebytype call and returns GH, the handle of the peer gateway
gwcalls:();
GH:0Ni;
mockgethandle:{[pt;sel] `gwcalls set gwcalls,enlist (pt;sel); GH};
mocktimer:{[] enlist[`addjob]!enlist {[id;f;p;period;mode;opts]}};
mockservers:{[] `startup`gethandlebytype!({[c]};mockgethandle)};
mockdeps:{[] `log`timer`servers!(mocklog[];mocktimer[];mockservers[])};
without:{[k] k _ mockdeps[]};

/ the [anycache] section, with the values of TorQ's tests/setter/cacheconfig.json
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

/ run init again from a clean registered flag, with the given config
reinit:{[c] setpriv[`registered;0b]; setter[`init][c;mockdeps[]];};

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
