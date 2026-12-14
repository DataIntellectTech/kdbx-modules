/ di.anycache - getter for AnyCache; see anycache.md

cfg:use`di.util.cfg;

/ the keys of the anycache setting that every process needs, shared with the setter
required:`cachename`asyncprocessname`cacherootdir`componentcaches;

/ a symbol or a string as a string
asstring:{[x] $[-11h=type x;string x;x]};

init:{[config;deps]
  / config - dict with an anycache key, the dict of cache settings:
  /   cachename         (string or symbol) - name of the cache; static builds live under <cacherootdir>/<cachename>
  /   asyncprocessname  (string or symbol) - prefix of the folders that requestnewcache writes
  /   cacherootdir      (string or symbol) - root folder of the caches; a relative path resolves under TORQXDATAHOME
  /   componentcaches   (dict)             - component cache name -> its settings; only the names are used here
  / outside di.torq pass a hand-built dict, e.g. enlist[`anycache]!enlist section
  / deps - (enlist`log)!enlist logdict, as di.util.log's logdict
  /   `log: `info`warn`error!({[c;m]};{[c;m]};{[c;m]}) - required
  if[not 99h=type deps;'"di.anycache: deps must be a dict with a `log key"];
  if[not `log in key deps;'"di.anycache: log dependency is required; pass `info`warn`error functions keyed on `log - see di.util.log"];
  if[not 99h=type deps`log;'"di.anycache: log must be a dict of `info`warn`error functions"];
  if[not all `info`warn`error in key deps`log;'"di.anycache: log dict must have `info`warn`error keys"];
  if[not 99h=type config;'"di.anycache: config must be a dict with an anycache section"];
  if[not `anycache in key config;'"di.anycache: config must have an anycache section"];
  section:config`anycache;
  if[not 99h=type section;'"di.anycache: the anycache section must be a dict"];
  missing:required except key section;
  if[count missing;'"di.anycache: the anycache section is missing key(s): ",", " sv string missing];
  if[not 99h=type section`componentcaches;'"di.anycache: componentcaches must be a dict keyed on component cache name"];
  / convert everything before storing any of it, so a bad value leaves the module untouched
  cn:(cfg`assym)section`cachename;
  ap:asstring section`asyncprocessname;
  rd:`$(cfg`resolvedir)[(cfg`datahome)[];section`cacherootdir];
  cc:key section`componentcaches;
  .z.m.log:deps`log;
  .z.m.cachename:cn;
  .z.m.asyncprocessname:ap;
  .z.m.cacherootdir:rd;
  .z.m.components:cc;
  };

loadcaches:{[]
  / load each component cache of the newest static build into root .anycache.cache.<component>
  / reads through the <cachename> symlink the setter keeps on the newest build, so static mode only
  root:` sv (hsym cacherootdir),cachename,cachename;
  paths:{[r;c] ` sv r,c,`data}[root] each components;
  names:` sv' `.anycache.cache,/:components;
  names set' get each paths;
  };

requestnewcache:{[args]
  / write a request, one query per component cache, as the args file of a new <asyncprocessname>_<timestamp> folder
  / returns the path of the args file
  maincache:` sv (hsym cacherootdir),cachename,`$asyncprocessname,"_",string .z.P;
  :(` sv maincache,`args) set args;
  };
