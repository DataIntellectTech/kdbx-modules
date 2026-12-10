/ mock dependencies and fixture helpers for test.csv, loaded from the repo root; init stores module state, so run in its own q session

/ a private module variable, for white-box tests
mpriv:{[f] get ` sv `.m.di.0anycache,f};

/ no-op logger in the shape of di.util.log's logdict
mocklog:{[] `info`warn`error!({[c;m]};{[c;m]};{[c;m]})};
mockdeps:{[] (enlist`log)!enlist mocklog[]};
without:{[k] k _ mockdeps[]};

/ the [anycache] section, with the values of TorQ's tests/setter/cacheconfig.json
CACHEROOT:"/tmp/di_anycache_k4unit";
SECTION:`cachename`asyncprocessname`cacherootdir`componentcaches!("myfirstcache";"asynccache";CACHEROOT;
  `cache1`cache2!(`datasource`staticmode!("rdb";"select by sym from trade");`datasource`staticmode!("rdb";"select by sym from quote")));

/ the settings dict di.torq passes: the section among the other keys
withsection:{[s] `anycache`procname!(s;`getter1)};
basecfg:{[] withsection SECTION};

/ 1b if init with this config and deps signals an error matching pat
initerr:{[c;d;pat] .[{[c;d] ac[`init][c;d];0b};(c;d);{[p;e] e like p}[pat]]};

/ 1b if init names the section key k when it is missing
missingerr:{[k] initerr[withsection k _ SECTION;mockdeps[];"*missing key(s): ",(string k),"*"]};
