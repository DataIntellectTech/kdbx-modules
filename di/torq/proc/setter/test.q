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

/ the timer and servers deps hold only the contract keys: init part A never calls them
mocktimer:{[] enlist[`addjob]!enlist {[id;f;p;period;mode;opts]}};
mockservers:{[] `startup`gethandlebytype!({[c]};{[pt;sel]})};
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
