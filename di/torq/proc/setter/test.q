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
