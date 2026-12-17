/ di.torq.proc.setter - AnyCache setter: builds caches through the gateway, writes them to disk and serves a read API; see setter.md

cfg:use`di.util.cfg;
named:cfg`named;
astimespan:cfg`astimespan;
aslong:cfg`aslong;
assym:cfg`assym;

opt:{[config;k;dflt] $[k in key config;config k;dflt]};

/ timers, connections and root names are set up once
registered:0b;

/ the keys of the anycache setting that every process needs, shared with the getter
required:`cachename`asyncprocessname`cacherootdir`componentcaches;

/ the functions published at root as .anycache.setter.<name>, for IPC callers, as in TorQ
rootapi:`detectandwritecache`flushcaches`getcache`cachebuilds`latestcache;

/ a symbol or a string as a string
asstring:{[x] $[-11h=type x;string x;x]};

/ 1b if d is a dict holding every key in k
hasall:{[d;k] $[99h=type d;all k in key d;0b]};

/ di.eodtime init dict: timezones as symbols, rolltimeoffset as a timespan
eoddeps:{[config;logdep]
  if[`eodtime in key config;logdep[`warn][`init;"[eodtime] section ignored: set rolltimezone, datatimezone and rolltimeoffset at the top level"]];
  d:()!();
  if[`rolltimezone in key config;d:d,enlist[`rolltimezone]!enlist assym config`rolltimezone];
  if[`datatimezone in key config;d:d,enlist[`datatimezone]!enlist assym config`datatimezone];
  if[`rolltimeoffset in key config;d:d,enlist[`rolltimeoffset]!enlist named[`rolltimeoffset;astimespan`second;config`rolltimeoffset]];
  / log first, then the eodtime keys
  (enlist[`log]!enlist logdep),d
  };

/ run on the rdb or hdb around each query, so a result over maxrows or maxresultmb errors there and is never sent back through the gateway
/ kept as a string so the server evaluates it in its own root namespace; joined from pieces to keep each line short
limitquery:"{[query;maxrows;maxmb] result:value query; ",
  "if[maxrows<count result; '\"result has \",(string count result),\" rows, over the maxrows of \",string maxrows]; ",
  "if[maxmb<sizemb:(-22!result)%1024*1024; '\"result is \",(string sizemb),\" MB, over the maxresultmb of \",string maxmb]; ",
  "result}";

init:{[config;deps]
  / config - the settings dict di.torq passes: top-level tunables (defaults in di/torq/settings/setter.q) and the anycache setting
  /   procname (symbol) - this process's name, as written in the cache folders
  /   anycache (dict) - shared with the getter:
  /     cachename         (string or symbol) - name of the cache; static builds live under <cacherootdir>/<cachename>
  /     asyncprocessname  (string or symbol) - prefix of the folders that hold cache requests
  /     cacherootdir      (string or symbol) - root folder of the caches; a relative path resolves under TORQXDATAHOME
  /     componentcaches   (dict)             - component cache name -> its settings
  /   mode              (string) - "request" builds a cache when a request is written; anything else is static, built on a timer
  /   interval          (timespan) - time between static builds; required in static mode, no default
  /   cachestokeep      (long) - builds to keep on disk; maxrows (long) - most rows a query may return from each server
  /   maxresultmb       (number) - most MB a query may return; flushhours (number) - hours a build is kept before the flush deletes it
  /   querytimeout      (timespan) - longest a query may take; maxdatespan (long) - most days a request query may cover
  /   rolltimezone, datatimezone, rolltimeoffset - optional, passed to di.eodtime
  / deps - log, timer and servers function dicts, as injected by di.torq
  /   `log: `info`warn`error!(...) - see di.util.log
  /   `timer: needs `addjob - see di.timer
  /   `servers: needs `startup`gethandlebytype - see di.torq.servers
  if[not 99h=type deps;'"di.torq.proc.setter: deps must be a dict with `log`timer`servers keys"];
  if[not `log in key deps;'"di.torq.proc.setter: log dependency is required - see di.util.log"];
  if[not `timer in key deps;'"di.torq.proc.setter: timer dependency is required - see di.timer"];
  if[not `servers in key deps;'"di.torq.proc.setter: servers dependency is required - see di.torq.servers"];
  if[not hasall[deps`log;`info`warn`error];'"di.torq.proc.setter: log dict must have `info`warn`error keys - see di.util.log"];
  if[not hasall[deps`timer;enlist`addjob];'"di.torq.proc.setter: timer dict must have an `addjob key - see di.timer"];
  if[not hasall[deps`servers;`startup`gethandlebytype];
    '"di.torq.proc.setter: servers dict must have `startup`gethandlebytype keys - see di.torq.servers"];
  if[registered;:deps[`log][`info][`init;"already initialised"]];
  if[not 99h=type config;'"di.torq.proc.setter: config must be a dict with an anycache section"];
  if[not `anycache in key config;'"di.torq.proc.setter: config must have an anycache section"];
  section:config`anycache;
  if[not 99h=type section;'"di.torq.proc.setter: the anycache section must be a dict"];
  missing:required except key section;
  if[count missing;'"di.torq.proc.setter: the anycache section is missing key(s): ",", " sv string missing];
  if[not 99h=type section`componentcaches;'"di.torq.proc.setter: componentcaches must be a dict keyed on component cache name"];
  isreq:"request"~opt[config;`mode;"static"];
  if[(not isreq) and not `interval in key config;
    '"di.torq.proc.setter: interval is required in static mode - set interval in the app's settings"];
  / convert everything before storing any of it, so a bad value leaves the module untouched
  / defaults match di/torq/settings/setter.q
  cn:asstring section`cachename;
  ap:asstring section`asyncprocessname;
  rd:(cfg`resolvedir)[(cfg`datahome)[];section`cacherootdir];
  keep:named[`cachestokeep;aslong;opt[config;`cachestokeep;3]];
  rows:named[`maxrows;aslong;opt[config;`maxrows;10000000]];
  span:named[`maxdatespan;aslong;opt[config;`maxdatespan;7]];
  tmo:named[`querytimeout;astimespan`second;opt[config;`querytimeout;0D00:01:00]];
  ivl:$[isreq;0Nn;named[`interval;astimespan`second;config`interval]];
  .z.m.cachename:cn;
  .z.m.asyncprocessname:ap;
  .z.m.cacherootdir:rd;
  .z.m.componentcaches:section`componentcaches;
  .z.m.procname:config`procname;
  .z.m.isrequest:isreq;
  .z.m.cachestokeep:keep;
  .z.m.maxrows:rows;
  .z.m.maxdatespan:span;
  .z.m.querytimeout:tmo;
  / left uncast, as TorQ does
  .z.m.maxresultmb:opt[config;`maxresultmb;1024];
  .z.m.flushhours:opt[config;`flushhours;24];
  .z.m.interval:ivl;
  .z.m.log:deps`log;
  .z.m.timer:deps`timer;
  .z.m.servers:deps`servers;
  .z.m.os:use`di.os;
  .z.m.eod:use`di.eodtime;
  (.z.m.eod`init)[eoddeps[config;deps`log]];
  / set last of the checks so a failed init registers nothing, and before the timers so that a retry after a failure below can't add them twice
  .z.m.registered:1b;
  / published before the timers and connections, as TorQ defines these names at load, so they don't depend on startup working
  {set[` sv `.anycache.setter,x;.z.m x]} each rootapi;
  if[not isreq;registertimers[]];
  registerflushtimer[];
  registerconnections config;
  };

unfinishedcaches:{[build]
  / the component caches of a main cache build that have no end token yet
  compaths:` sv' build,/:key componentcaches;
  key[d] where not `end in/: value d:compaths!key each compaths
  };

trapcomponent:{[cachepath;args]
  / build one component cache; an error is logged and counts as a failed build
  .[generateandwritecache;(cachepath;args);{[cachepath;err]
    .z.m.log[`error][`anycache;"cache build failed for component cache ",(string last ` vs cachepath),": ",err];0b}[cachepath]]
  };

detectandwritecache:{[]
  / the setter's main function: build the caches, and complete the main cache build once every component cache is built
  / static mode's timer runs it every interval, and in request mode it builds the request when triggered
  / if a component cache fails, this run's component caches are removed and the build is not completed
  cacheinfo:detectcachetobuild[];
  writetoken[;`start] each cachepath:cacheinfo`cachepath;
  success:trapcomponent'[cachepath;cacheinfo`args];
  if[not all success;
    .z.m.log[`error][`anycache;"main cache build failed, not completing ",1_string first ` vs first cachepath];
    cleanupcache each cachepath;
    :(::)];
  writetoken[;`end] each cachepath;
  / stop here if there are still caches to be built in the main cache; skipped when this run had nothing to build
  if[count cachepath;
    build:first ` vs first cachepath;
    remaining:unfinishedcaches build;
    if[count remaining;
      .z.m.log[`info][`anycache;"main cache build ",(1_string build)," still has component caches to build: ",
        (", " sv string last each ` vs' remaining),", not completing yet"];
      :(::)]];
  completecache cacheinfo`maincachepath
  };

writetoken:{[dir;stage]
  / save the current time as the start or end token of a folder; returns the token file
  (` sv dir,stage) set .z.P
  };

getlatestcache:{[caches;cachename;cachewithmaxstarttime]
  / a new build's name and 1b, or the newest build's path and 0b
  / a new build starts when there is none, in request mode, or when the newest started more than interval minus 3 seconds ago
  if[isrequest or 0 = count caches;:`cachename`newcache!(cachename,"_",string .z.P;1b)];
  if[(interval - 0D00:00:03) < .z.P - "P"$@[last "_" vs string cachewithmaxstarttime;13 16 19;:;"::."];
    :`cachename`newcache!(cachename,"_",string .z.P;1b)];
  `cachename`newcache!(cachewithmaxstarttime;0b)
  };

detectcachetobuild:{[]
  / pick the main cache build to write to, either a new one or the newest one to resume, and list its unfinished component caches
  / returns the main cache path, the unfinished component cache paths and each one's args
  maincachepath:cachefolder[];
  caches:` sv' maincachepath,'(key maincachepath) where (key maincachepath) like cachename,"_*";
  cachewithmaxstarttime:`;
  if[not 0 = count caches;cachewithmaxstarttime:starts ? max starts:caches!{get ` sv x,`start} each caches];
  chosen:getlatestcache[caches;cachename;cachewithmaxstarttime];
  if[chosen`newcache;
    cachewithmaxstarttime:` sv maincachepath,`$chosen`cachename;
    writetoken[cachewithmaxstarttime;`start]];
  .z.m.log[`info][`anycache;$[chosen`newcache;"starting new main cache build ";"resuming main cache build "],1_string cachewithmaxstarttime];
  compaths:` sv' cachewithmaxstarttime,/:key componentcaches;
  incomplete:key[d2] where not `end in/: value d2:compaths!key each compaths;
  .z.m.log[`info][`anycache;"component caches to build: ",$[count incomplete;", " sv string last each ` vs' incomplete;"none"]];
  writetoken[;procname] each incomplete;
  args:(count incomplete)#enlist`;
  if[isrequest;
    argpaths:` sv' maincachepath,'(key maincachepath) where (key maincachepath) like asyncprocessname,"*";
    maxstarttime:string first max "P"$-1#' "_" vs' string argpaths;
    argwithmaxstarttime:first argpaths where argpaths like "*",maxstarttime;
    args:get ` sv argwithmaxstarttime,`args];
  `maincachepath`cachepath`args!(maincachepath;incomplete;args)
  };

generateandwritecache:{[cachepath;args]
  / query the data for a component cache through the gateway and save it as an anymap in the component cache's folder
  / static mode takes the query and data sources from the component cache's settings, request mode from args
  / returns 1b if the data was saved, otherwise logs why and returns 0b
  component:last ` vs cachepath;
  connectiondetails:`$trim each "," vs (componentcaches component)`datasource;
  if[`rdb`hdb ~ connectiondetails;connectiondetails:`hdb`rdb];
  querydetails:$[isrequest;args`query;(componentcaches component)`staticmode];
  / request queries must have a date or date span
  if[not $[isrequest;checkdates[component;querydetails];1b];:0b];
  if[isrequest;connectiondetails:requestservertypes querydetails];
  gateway:.z.m.servers[`gethandlebytype][`gateway;`any];
  .z.m.log[`info][`anycache;"requesting data for component cache ",(string component)," from ",(", " sv string connectiondetails)];
  cache:querygateway[gateway;querydetails;connectiondetails];
  / the gateway sends errors back as strings
  if[10h=type cache;
    .z.m.log[`error][`anycache;"query for component cache ",(string component)," failed on the gateway: ",cache];:0b];
  / each server's result is under the size limit; return an error if they are over it once joined
  if[maxresultmb < sizemb:(-22!cache)%1024*1024;
    .z.m.log[`error][`anycache;"result for component cache ",(string component)," is ",(string sizemb)," MB, over the maxresultmb of ",
      (string maxresultmb),", not saving"];:0b];
  .z.m.log[`info][`anycache;"saving data for component cache ",(string component)," to ",1_string datapath:` sv cachepath,`data];
  (hsym datapath) 1: cache;
  .z.m.log[`info][`anycache;"data save completed for component cache ",string component];
  1b
  };

queryservertype:{[gateway;query;servertype]
  / run a query on one server type through the gateway and wait for the result
  if[isrequest and `rdb~servertype;query:dropdatefilter query];
  / send the query to the gateway asynchronously and flush it, then wait for the gateway's reply
  / the server checks the result against maxrows and maxresultmb, and the gateway gives up after querytimeout
  neg[gateway](`.gw.asyncexecjpt;(limitquery;query;maxrows;maxresultmb);enlist servertype;raze;();querytimeout);
  neg[gateway][];
  gateway[]
  };

querygateway:{[gateway;query;servertypes]
  / run a query on each server type through the gateway and join the results
  / an error string from a server is returned alone; a date column that is not a key is dropped before the join
  results:queryservertype[gateway;query] each servertypes;
  if[any errors:10h=type each results;:first results where errors];
  raze {$[(`date in cols x) and not `date in keys x;delete date from x;x]} each results
  };

/ --- request-mode date checks ----------------------------------------------------------------

isdatefilter:{[constraint]
  / 1b if a where clause constraint from parse filters on date, e.g. (within;`date;(enlist;2026.11.03;2026.11.04))
  $[1<count constraint;`date~constraint 1;0b]
  };

tofunctional:{[query]
  / a request query as a functional select: qsql strings are parsed, functional forms are returned as they are
  / the where clause is left as a list of constraints, the shape ?[t;c;b;a] takes, so value runs it on the rdb or hdb
  if[10h=type query;parsed:parse query;:@[parsed;2;:;raze parsed 2]];
  query
  };

requestservertypes:{[query]
  / the server types a request query needs: the hdb if it asks for before today, and the rdb if it asks for today
  datefilter:c where isdatefilter each c:(tofunctional query) 2;
  dates:raze {$[enlist~first x;1_x;x]} each last each datefilter;
  today:.z.m.eod[`getday] .z.p;
  `hdb`rdb where (today > min dates;0 < count ?[([] date:enlist today);datefilter;0b;()])
  };

dropdatefilter:{[query]
  / a request query with its date filter dropped, as a functional select for the rdb
  parsed:tofunctional query;
  @[parsed;2;:;c where not isdatefilter each c:parsed 2]
  };

reject:{[component;why]
  / log why a request query for a component cache is not built; returns 0b
  .z.m.log[`error][`anycache;"query for component cache ",(string component)," ",why,", not building"];
  0b
  };

checkdates:{[component;query]
  / 1b if a request query is a qsql string or functional select that filters on date first, on a date, list of dates or date range of at most
  / maxdatespan days; otherwise logs why and returns 0b
  / for a string the date-first check is on the query text, so the date must be written as where date in, = or within;
  / for a functional select the first constraint must filter on date with =, within or in
  if[not type[query] in 0 10h;:reject[component;"is not a qsql string or a functional select"]];
  datefirst:$[10h=type query;
    any query like/:("* where date in *";"* where date = *";"* where date within *");
    $[count c:query 2;isdatefilter[first c] and (first first c) in (=;within;in);0b]];
  if[not datefirst;:reject[component;"does not filter on a date first"]];
  parsed:tofunctional query;
  if[not ((?)~first parsed) and type[parsed 3] in -1 99h;:reject[component;"is not a select"]];
  constraints:parsed 2;
  constraints:constraints where (first each constraints) in (=;within;in);
  d:raze {$[enlist~first x;1_x;x]} each last each constraints where `date~/:constraints[;1];
  dates:d where -14h=type each d;
  if[(not count dates) or count[d]>count dates;:reject[component;"has no date, or an invalid value"]];
  if[.z.m.eod[`getday][.z.p] < min dates;:reject[component;"only asks for days after today"]];
  if[(maxdatespan < span:1+(max dates)-min dates) or maxdatespan < count dates;
    :reject[component;"spans ",(string span)," days, over the maxdatespan of ",string maxdatespan]];
  1b
  };

cleanupcache:{[cachepath]
  / remove a component cache that failed to build from the main cache folder
  / the folder holds token files, so use deldir rather than hdel, which only removes empty folders
  .z.m.log[`info][`anycache;"removing failed component cache ",1_string cachepath];
  .z.m.os[`deldir] cachepath
  };

deleteoldcache:{[cachepath]
  / delete an old cache
  .z.m.log[`info][`anycache;"deleting old cache ",1_string cachepath];
  .z.m.os[`deldir] cachepath
  };

removeoldrequestcaches:{[maincachepath]
  / in request mode keep the newest cachestokeep main cache builds and cache requests, and delete the rest
  / folder names end in their start timestamp, so sorting by name sorts by age
  names:key maincachepath;
  old:raze {[k;n;p] neg[k] _ asc n where n like p}[cachestokeep;names] each (cachename;asyncprocessname),\:"_*";
  deleteoldcache each ` sv' maincachepath,'old;
  };

shell:{[cmd]
  / the shell commands that link a build go through here, so tests can capture them
  system cmd
  };

linkunix:{[maincachepath;latest;name]
  / point the <cachename> symlink at the newest build
  shell"ln -sfn ",latest," ",(1_string maincachepath),"/",name
  };

linkwindows:{[maincachepath;latest;name]
  / replace the <cachename> junction with one that points at the newest build
  target:.z.m.os[`topath] ` sv maincachepath,`$latest;
  link:.z.m.os[`topath] ` sv maincachepath,`$name;
  shell"cmd /c if exist \"",link,"\" rmdir \"",link,"\"";
  shell"cmd /c mklink /J \"",link,"\" \"",target,"\""
  };

/ what completecache does to link <cachename> to the newest build, by mode
/ TorQ's not isrequest or NT reads as not[isrequest or NT]: request mode makes no link, Windows makes only the junction
linkers:`request`unix`windows!({[m;l;n]};linkunix;linkwindows);

completecache:{[maincachepath]
  / complete the newest main cache build once all its component caches are built, by writing its end token
  / static mode points the <cachename> link at the newest build and deletes the older builds
  / request mode deletes all but the newest cachestokeep builds and requests
  name:string last ` vs maincachepath;
  caches:` sv' maincachepath,'(key maincachepath) where (key maincachepath) like name,"_*";
  latest:string last ` vs starts ? max starts:caches!{get ` sv x,`start} each caches;
  latestpath:` sv maincachepath,`$latest;
  writetoken[latestpath;`end];
  .z.m.log[`info][`anycache;"main cache build completed ",1_string latestpath];
  if[isrequest;removeoldrequestcaches maincachepath];
  linkers[$[isrequest;`request;.z.m.os[`iswindows];`windows;`unix]][maincachepath;latest;name];
  if[not isrequest;
    old:{[a;x] x where not x like a,"_*"}[asyncprocessname] (key maincachepath) except `$(name;latest);
    deleteoldcache each ` sv' maincachepath,'old];
  };

oldcaches:{[maincachepath]
  / Windows has no find, so work out the age of each entry in the main cache folder in q instead
  paths:` sv' maincachepath,'key maincachepath;
  times:{$[`end in k:key x;get ` sv x,`end;`start in k;get ` sv x,`start;"P"$last "_" vs string last ` vs x]} each paths;
  paths where times < .z.P-"n"$0D01*flushhours
  };

flushcaches:{[]
  / delete the caches more than flushhours old
  folder:cachefolder[];
  if[() ~ key folder;:(::)];
  old:$[.z.m.os[`iswindows];oldcaches folder;
    hsym `$system "find \"",(1_string folder),"\" -mindepth 1 -maxdepth 1 -mmin +",string "j"$60*flushhours];
  deleteoldcache each old
  };

/ --- read API --------------------------------------------------------------------------------

readtoken:{[dir;stage]
  / the time saved in a folder's start or end token; null if that token has not been written yet
  $[stage in key dir;get ` sv dir,stage;0Np]
  };

cachefolder:{[]
  / the folder that holds the main cache builds
  hsym `$cacherootdir,"/",cachename
  };

cachebuilds:{[]
  / the main cache builds on disk, newest first, with their start and end times and component caches
  folder:cachefolder[];
  builds:(key folder) where (key folder) like cachename,"_*";
  paths:` sv' folder,'builds;
  `start xdesc ([]
    build:builds;
    start:readtoken[;`start] each paths;
    end:readtoken[;`end] each paths;
    componentcaches:{", " sv string key[x] except `start`end} each paths)
  };

latestcache:{[]
  / the path of the newest completed main cache build; null if there is none yet
  done:exec build from cachebuilds[] where not null end;
  $[count done;` sv cachefolder[],first done;`]
  };

getcache:{[component]
  / the data of a component cache from the newest completed build, with a keyed table unkeyed
  if[null latest:latestcache[];'"no completed cache build on disk"];
  data:get ` sv latest,component,`data;
  $[.Q.qt data;0!data;data]
  };

registertimers:{[]
  / static mode builds the cache every interval, the first build a second after init
  (.z.m.timer`addjob)[`setterbuild;detectandwritecache;();interval;3h;
    `startattime`maxtime`description!(.z.p+0D00:00:01;0Wp;"Running static cachebuilder on a timer")];
  };

registerflushtimer:{[]
  / every hour, the first flush an hour after init
  (.z.m.timer`addjob)[`setterflush;flushcaches;();0D01;3h;
    `startattime`maxtime`description!(.z.p+0D01;0Wp;"Delete caches older than flushhours, checked every hour")];
  };

registerconnections:{[config]
  / connect to the gateway and the rdb, as the settings say
  conns:(cfg`astoklist)opt[config;`connections;`gateway`rdb];
  (.z.m.servers`startup)[config,enlist[`connections]!enlist conns];
  };
