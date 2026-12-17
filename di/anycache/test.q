/ mock dependencies and fixture helpers for test.csv, loaded from the repo root; init stores module state, so run in its own q session

/ a private module variable, for white-box tests
mpriv:{[f] get ` sv `.m.di.0anycache,f};

/ no-op logger in the shape of di.util.log's logdict
mocklog:{[] `info`warn`error!({[c;m]};{[c;m]};{[c;m]})};
mockdeps:{[] (enlist`log)!enlist mocklog[]};
without:{[k] k _ mockdeps[]};

/ the anycache setting, with the values of TorQ's tests/setter/cacheconfig.json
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

/ one static build with two component caches, and the <cachename> symlink the setter keeps on the newest build
BUILD:"myfirstcache_fixture";
TRADE:([]sym:`AAPL`GOOG;px:1 2f;note:("a";"bb"));
QUOTE:([]sym:`AAPL`GOOG;bid:3 4f;ask:5 6f);
buildfixture:{[]
  b:CACHEROOT,"/myfirstcache/",BUILD;
  system "mkdir -p ",b,"/cache1 ",b,"/cache2";
  (hsym `$b,"/cache1/data") 1: TRADE;
  (hsym `$b,"/cache2/data") 1: QUOTE;
  system "ln -sfn ",BUILD," ",CACHEROOT,"/myfirstcache/myfirstcache";
  };

/ a request as TorQ's docs build it: one query per component cache
QUERIES:("select from trade where date = 2026.10.28";"select from quote where date = 2026.10.28");
ARGS:`cache1`cache2!{enlist[`query]!enlist x} each QUERIES;

/ the same request as functional selects, the list (?;table;where;by;columns) with its arguments already evaluated
FQUERIES:((?;`trade;((=;`date;2026.10.28);(=;`sym;enlist`AAPL));0b;());(?;`quote;((=;`date;2026.10.28);(=;`sym;enlist`AAPL));0b;()));
FARGS:`cache1`cache2!{enlist[`query]!enlist x} each FQUERIES;

/ remove everything the tests wrote
teardown:{[] system "rm -rf ",CACHEROOT;};
