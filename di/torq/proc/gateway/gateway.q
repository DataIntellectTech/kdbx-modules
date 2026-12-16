/ di.torq.proc.gateway - query gateway over di.torq.servers (connections), di.serverselect (registry and routing),
/ di.asyncdispatch (scatter-gather) and di.dataaccess (getdata); entry points are published at root as .gw.*
/ backends advertise attributes through .proc.getattributes, refreshed at each eod reload

/ shared config helpers - see di.util.cfg
cfg:use`di.util.cfg;
aslist:cfg`aslist;
assym:cfg`assym;
astoklist:cfg`astoklist;
named:cfg`named;
astimespan:cfg`astimespan;
asbool:cfg`asbool;

/ di.eodtime init dict from the tickerplants' roll settings, parsed as they parse them (di.torq.proc.segmentedtp)
rolldeps:{[config;logdep]
  / only the keys present, so di.eodtime keeps its defaults for the rest
  d:assym each (`rolltimezone`datatimezone inter key config)#config;
  if[`rolltimeoffset in key config;d:d,enlist[`rolltimeoffset]!enlist named[`rolltimeoffset;astimespan[`second];config`rolltimeoffset]];
  :(enlist[`log]!enlist logdep),d;
  };

/ partitions as the tickerplant rolls them, through di.eodtime: the partition of a data-clock time, the time a
/ partition starts, and the start of the current one
partof:{[t] (.z.m.roll`getpartition) t};
partstart:{[d] (.z.m.roll`getpartitionstart) d};
daystart:{[] partstart partof .z.p+(.z.m.roll`getdailyadjustment)[]};

knownservers:{[]
  / the active backends, and for a type with none up its last registered one, so a down type's range still routes to
  / it and getdata says it's inactive
  s:0!(.z.m.srvsel`getserverstable)[];
  a:exec distinct servertype from s where active;
  select from s where active or serverid in value exec max serverid by servertype from s where not servertype in a
  };

advertisedpartitions:{[]
  / the partitions each known backend type advertises, for the types that advertise any; a per-table dict is razed
  pd:{$[99h<>type x;`date$();`partition in key x;raze x`partition;`date$()]};
  t:select servertype,d:pd each attributes from knownservers[];
  :select from (select d:raze d by servertype from t) where 0<count each d;
  };

advertisedschemas:{[]
  / getdata's table!columns: each advertised table with the union of the columns advertised for it, (::) if none
  s:select procname,attributes from knownservers[] where {$[99h=type x;`tables in key x;0b]} each attributes;
  a:s`attributes;
  t:distinct raze {$[11h=abs type x`tables;(),x`tables;`$()]} each a;
  if[not count t;.z.m.log[`warn][`gateway;"no backend advertises tables: getdata checks no names"];:()!()];
  / a schema that isn't table!column symbols is ignored
  v:{$[`schema in key x;$[(99h=type s) and 11h=type key s:x`schema;all 11h=type each value s;0b];1b]} each a;
  if[count w:where not v;.z.m.log[`warn][`gateway;"ignoring malformed schema(s) from: ",", " sv string s[`procname] w]];
  c:{[a;t] distinct raze {[t;x] $[`schema in key x;$[t in key s:x`schema;s t;`$()];`$()]}[t] each a}[a where v] each t;
  if[count u:t where n:0=count each c;.z.m.log[`warn][`gateway;"no schema, so getdata checks no columns of: ",", " sv string u]];
  :t!@[c;where n;:;(::)];
  };

/ getdata's partitions and schemas from what the backends advertise, on connect and at reloadend
refreshrouting:{[]
  (.z.m.da`setpartitions)[.z.m.partitions:buildpartitions[]];
  (.z.m.da`setschemas)[.z.m.schemas:advertisedschemas[]];
  };

/ di.dataaccess partition coverage from the clock: rdb holds the current partition, hdb earlier ones
todaypartitions:{[] mid:daystart[]; ([]servertype:`rdb`hdb;coverfrom:(mid;-0Wp);coverto:(0Wp;mid-1))};

buildpartitions:{[]
  / di.dataaccess partition coverage from the dates the backends advertise (a port of TorQ's partdict); the earliest
  / type covers all time before it and the latest all time after it. Without advertised dates, or with any that are
  / not dates, todaypartitions
  if[not count p:advertisedpartitions[];:todaypartitions[]];
  / the rdb or hdb, with a known server but no partition, is left out of getdata, as from one older than this gateway
  a:exec distinct servertype from knownservers[];
  if[count m:(exec servertype from todaypartitions[]) inter a except exec servertype from p;
    .z.m.log[`warn][`gateway;"left out of getdata as they advertise no partition: ",", " sv string m]];
  if[not all 14h=type each exec d from p;
    .z.m.log[`warn][`gateway;"advertised partitions are not all dates, so getdata routes rdb today, hdb before today"];
    :todaypartitions[]];
  / module functions are called outside qsql, which resolves names at root
  p:0!p;
  p:`coverfrom xasc ([]servertype:p`servertype;coverfrom:partstart min each p`d;coverto:-1+partstart 1+max each p`d);
  / a type starts after the earlier type ends, so a date held twice is read once
  p:update coverfrom:coverfrom|1+prev coverto from p;
  :update coverfrom:@[coverfrom;0;:;-0Wp],coverto:@[coverto;-1+count i;:;0Wp] from p;
  };

/ resolve a client's servertype argument (symbol, symbol list or attribute dict) to a servertype symbol list
resolvetypes:{[st]
  $[99h=type st;
    distinct exec servertype from (.z.m.srvsel`getserverstable)[] where serverid in raze (.z.m.srvsel`getserverids)[st];
    aslist assym st]
  }

/ register the connected backends from di.torq.servers into di.serverselect, skipping active handles
registerbackends:{[]
  ct:raze {[t] select w,proctype,procname,hpup,attributes from (.z.m.svc`getservers)[t] where not null w} each .z.m.backendtypes;
  if[count ct;
    (.z.m.srvsel`addserversfromtable)[.z.m.backendtypes;ct];
    .z.m.log[`info][`gateway;"registered ",(string count ct)," backend server(s): ",", " sv string exec distinct proctype from ct]];
  }

refreshattributes:{[]
  / re-read each active backend's .proc.getattributes; one without it reports ()!(), as on connect, and one whose call
  / fails or doesn't return a dict keeps its attributes
  h:exec handle from (.z.m.srvsel`getserverstable)[] where active;
  a:@[;({$[`getattributes in key`.proc;.proc.getattributes[];()!()]};`);{(::)}] each h;
  if[count f:h where not 99h=type each a;
    .z.m.log[`warn][`gateway;"attribute refresh failed or not a dict, attributes kept for handle(s): ",", " sv string f]];
  w:where 99h=type each a;
  (.z.m.srvsel`setattributes)'[h w;a w];
  .z.m.log[`info][`gateway;"refreshed the attributes of ",(string count w)," backend server(s)"];
  };

/ a date is a calendar day, as di.dataaccess's normtime and TorQ: a date start is its start, a date end its last nanosecond
daybound:{[isend;t] $[-14h<>type t;t;isend;-1+`timestamp$t+1;`timestamp$t]};

holdgetdata:{[dict]
  / during eod, hold a getdata covering more than one partition or reading the rdb before the current partition
  / (just after the roll the rdb still holds the one being moved)
  st:daybound[0b;dict`starttime];
  et:daybound[1b;dict`endtime];
  types:exec servertype from .z.m.partitions where coverfrom<=et,coverto>=st;
  :.z.m.eod and (1<count distinct types) or (`rdb in types) and st<daystart[];
  };

outofrange:{[dict]
  / a getdata whose range meets no type's advertised dates is refused, unless it starts after them all (the new day
  / before reloadend), which goes to the latest type; a dict missing its times is left for di.dataaccess's input checks;
  / a date is a calendar day, and a time is in the partition the tickerplant rolls it into
  p:exec d from advertisedpartitions[];
  if[(not count p) or not all 14h=type each p;:0b];
  r:{$[-12h<>type x;0Nd;(x>-0Wp) and x<0Wp;partof x;`date$x]} each daybound'[01b;dict`starttime`endtime];
  if[any null r;:0b];
  :not (r[0]>max raze p) or any {[r;x] (r[0]<=max x) and r[1]>=min x}[r] each p;
  };

/ client entry point .gw.getdata: di.dataaccess's getdata, held through eod by holdgetdata (a malformed dict never is);
/ a sync caller is answered with a deferred reply, so its errors are sent with -30!
getdata:{[dict]
  sync:@[{-30!x;1b};(::);0b];
  if[@[outofrange;dict;0b];
    e:.z.m.errorprefix,"no info found for that time range: it is outside the dates the backends hold";
    :$[sync;-30!(.z.w;1b;e);@[neg .z.w;e;()]]];
  if[@[holdgetdata;dict;0b];:.z.m.held,:enlist(.z.w;sync;dict)];
  if[not sync;:(.z.m.da`getdata)[dict]];
  @[(.z.m.da`getdatafull)[;();0Wn;1b];dict;{[h;p;e] -30!(h;1b;p,e)}[.z.w;.z.m.errorprefix]]}

/ answer a held getdata at reloadend on the new partitions; errors go to the client
release:{[h;sync;dict]
  .[(.z.m.da`getdatato)[h;;();0Wn;];(dict;sync);{[h;sync;e] e:.z.m.errorprefix,e; $[sync;@[-30!;(h;1b;e);{}];@[neg h;e;()]]}[h;sync]];
  };

/ drop the getdata requests held for a client that has disconnected
dropheld:{[wh] .z.m.held:.z.m.held where not wh=first each .z.m.held;};

/ --- permission hooks (di.permissions) ---------------------------------------------------
/ di.permissions publishes .pm.allowed and .pm.execas at root when it is loaded and enabled.
/ Both are tested for presence, as TorQ's gateway does, so a gateway running without the module
/ behaves exactly as it did before.

/ may this user run this query through the gateway at all
permitted:{[u;query] $[`allowed in key `.pm;.pm.allowed[u;query];1b]}

/ rewrite a query so the BACKEND re-checks it as the original user, rather than trusting the
/ gateway as the enforcement point. The guard runs at the backend, not here: the gateway cannot
/ know whether a given backend has permissions loaded, so the test travels with the query.
execas:{[query;u] ({[u;q] $[`execas in key `.pm;.pm.execas[q;u];$[`valp in key `.pm;.pm.valp q;value q]]};u;query)}

/ `permissioned` and di.permissions' own `enabled` are independent, as TorQ's .gw.permissioned is
/ independent of .pm.enabled - a gateway may be permissioned while a backend is not. Setting the
/ one without the other leaves a gateway that believes it is enforcing and is not, so say so.
checkpermissioned:{[]
  if[.z.m.permissioned and not `allowed in key `.pm;
    .z.m.log[`warn][`gateway;"permissioned=1b but di.permissions is not loaded here - queries are NOT checked at this gateway"]];
  }

/ client entry point .gw.asyncexecjpt: join, postback and timeout; errors become a reply to the client
asyncexecjpt:{[query;servertype;join;postback;timeout]
  u:.z.u;
  if[.z.m.permissioned;
    if[not permitted[u;query];
      @[neg .z.w;.z.m.errorprefix,"user is not permissioned to run this query from the gateway";()];
      :();
    ]];
  / unpermissioned, execas is the identity on the query, so the dispatch is unchanged
  q:$[.z.m.permissioned;execas[query;u];query];
  .[{[q;s;j;p;t] (.z.m.ad`execquery)[q;resolvetypes s;j;p;t;0b]};
    (q;servertype;join;postback;timeout);
    {[e] @[neg .z.w;.z.m.errorprefix,e;()]}];
  }

/ client entry point .gw.asyncexec: raze results, no postback, no timeout
asyncexec:{[query;servertype] asyncexecjpt[query;servertype;raze;();0Wn]}

/ client entry point .gw.syncexecj: deferred-sync reply; rejections are returned to the caller as errors
syncexecj:{[query;servertype;join]
  / an async caller cannot be deferred: reply with an error rather than leave it waiting
  if[not @[{-30!x;1b};(::);0b];@[neg .z.w;.z.m.errorprefix,"Incorrect function used: syncexec";()];:()];
  / the reply is deferred from here, so errors are sent with -30!
  .[{[u;q;s;j]
    if[.z.m.permissioned and not permitted[u;q];'.z.m.errorprefix,"user is not permissioned to run this query from the gateway"];
    (.z.m.ad`execquery)[$[.z.m.permissioned;execas[q;u];q];resolvetypes s;j;();0Wn;1b]};
    (.z.u;query;servertype;join);{[h;e] -30!(h;1b;e)}[.z.w]]}

/ client entry point .gw.syncexec: raze results
syncexec:syncexecj[;;raze]

/ eod reload start: hold multi-type queries until reloadend and error those already sent to a backend; TorQ also errors queued ones
reloadstart:{[]
  .z.m.eod:1b;
  m:"query did not return prior to eod reload";
  (.z.m.ad`errorinflight)[{1<count distinct x};m];
  (.z.m.da`erroropen)[m];
  .z.m.log[`info][`gateway;"eod reload start - holding multi-type queries until reloadend"];
  };

/ eod reload end: refresh backends, partitions and schemas, then run what was held
reloadend:{[]
  .z.m.eod:0b;
  registerbackends[];
  refreshattributes[];
  refreshrouting[];
  @[.z.m.ad`runqueued;::;{.z.m.log[`error][`gateway;"runqueued failed at reloadend: ",x]}];
  h:.z.m.held;
  .z.m.held:();
  release .' h;
  .z.m.log[`info][`gateway;"eod reload end - resuming queries, released ",string[count h]," held getdata request(s)"];
  };

/ eod reload gate .gw.reload, called by the wdb with `reloadstart or `reloadend
reload:{[msg]
  $[msg~`reloadstart;reloadstart[];msg~`reloadend;reloadend[];.z.m.log[`warn][`gateway;"unknown .gw.reload message: ",string msg]];
  }

init:{[config;deps]
  if[not all `log`timer`handlers`servers in key deps;'"di.torq.proc.gateway: log, timer, handlers and servers dependencies are required (servers is injected by di.torq)"];
  .z.m.log:deps`log;
  .z.m.timer:deps`timer;
  .z.m.backendtypes:$[`backendtypes in key config;astoklist config`backendtypes;`rdb`hdb];
  .z.m.errorprefix:$[`errorprefix in key config;config`errorprefix;"error: "];
  / check queries against di.permissions before dispatching, and run them on the backends as the
  / calling user. Independent of di.permissions' own `enabled`, as TorQ's .gw.permissioned is
  / independent of .pm.enabled - a gateway may be permissioned while a backend is not.
  .z.m.permissioned:$[`permissioned in key config;`boolean$config`permissioned;0b];
  / wire kxdash.q so KX Dashboards can query the gateway, as TorQ's .kxdash.enabled
  .z.m.kxdash:$[`kxdash in key config;named[`kxdash;asbool;config`kxdash];0b];
  / the tickerplants' roll, so getdata's partitions line up with theirs
  .z.m.roll:use`di.eodtime;
  (.z.m.roll`init)[rolldeps[config;deps`log]];
  .z.m.eod:0b;
  / getdata requests held through an eod reload, as (clienth;sync;dict)
  .z.m.held:();

  / di.serverselect - registry and routing
  .z.m.srvsel:use`di.serverselect;
  (.z.m.srvsel`init)[enlist[`log]!enlist deps`log];

  / di.asyncdispatch - servers from di.serverselect, result and error callbacks published at root .gw.*
  .z.m.ad:use`di.asyncdispatch;
  adcfg:()!();
  if[`synccallsallowed in key config;adcfg:adcfg,enlist[`synccallsallowed]!enlist`boolean$config`synccallsallowed];
  / log dep first, then config
  (.z.m.ad`init)[(enlist[`log]!enlist deps`log),adcfg];
  / param is sel, not ss, which is the built-in string search
  (.z.m.ad`setavailableservers)[{[sel;excludeinuse] select handle,servertype from sel[`getserverstable][] where active}[.z.m.srvsel]];
  set[`.gw.addserverresult;.z.m.ad`addserverresult];
  set[`.gw.addservererror;.z.m.ad`addservererror];
  (.z.m.ad`setcallbacks)[`.gw.addserverresult;`.gw.addservererror];
  / hold queued queries spanning more than one servertype through an eod reload, as TorQ's canberun
  (.z.m.ad`setholdfn)[{[st] .z.m.eod and 1<count distinct st}];

  / di.torq.servers - connect to the backend types and register them
  .z.m.svc:deps`servers;
  sconfig:config,(enlist`connections)!enlist .z.m.backendtypes;
  (.z.m.svc`startup)[sconfig];
  registerbackends[];
  / register backends that connect later through di.torq.servers' retry or discovery
  set[`.servers.connectcustom;{[rows] registerbackends[]; refreshrouting[]}];

  / di.dataaccess on the same asyncdispatch, with partitions and schemas refreshed at reloadend
  .z.m.da:use`di.dataaccess;
  da:`log`timer`partitions`schemas`eodtime!(deps`log;deps`timer;.z.m.partitions:buildpartitions[];.z.m.schemas:advertisedschemas[];
    `getpartition`getpartitionstart#.z.m.roll);
  (.z.m.da`init)[da,adcfg];

  / track client connects; on close clean up the handle as a backend and as a client
  hl:deps`handlers;
  (hl`register)[`.z.po;`;`gateway;10;{[wh] (.z.m.ad`addclientdetails)[wh]}];
  (hl`register)[`.z.pc;`;`gateway;10;{[wh] (.z.m.ad`removeserverhandle)[wh]; (.z.m.ad`removeclienthandle)[wh]; (.z.m.srvsel`setserveractive)[wh;0b]}];
  (hl`register)[`.z.pc;`;`gatewayheld;10;dropheld];
  / kxdash (kxdash.q): under di.torq the wiring is deferred through .proc.addinitlist, so it runs after
  / initpermissions (di.permissions owns .z.ps first) and before the .z.ps wrappers (clients, querylog, zpsignore),
  / and its hook sits inside them; without di.torq it runs at once
  if[.z.m.kxdash;$[100h<=type @[value;`.proc.addinitlist;0b];.proc.addinitlist (wirekxdash;hl);wirekxdash hl]];

  / publish the client entry points and the eod reload gate at root
  set[`.gw.asyncexec;asyncexec];
  set[`.gw.asyncexecjpt;asyncexecjpt];
  set[`.gw.syncexec;syncexec];
  set[`.gw.syncexecj;syncexecj];
  set[`.gw.getdata;getdata];
  set[`.gw.reload;reload];

  / housekeeping timers; mode 3h reschedules from the end of the previous run
  (.z.m.timer`addjob)[`gwtimeout;{(.z.m.ad`checktimeout)[]};();0D00:00:05;3h;()!()];
  (.z.m.timer`addjob)[`gwrmqueries;{(.z.m.ad`removequeries)[0D00:30]};();0D00:01;3h;()!()];
  (.z.m.timer`addjob)[`gwrminactive;{(.z.m.ad`removeinactive)[0D01:00]};();0D00:05;3h;()!()];
  (.z.m.timer`addjob)[`gwrmclients;{(.z.m.ad`removeclients)[0D01:00]};();0D00:05;1h;()!()];

  / di.torq calls .gateway.run[] after every module, the rule cascade and app code have loaded,
  / which is the earliest point at which di.permissions' root names are observable - init itself
  / runs before initpermissions, so the check cannot live there.
  set[`.gateway.run;checkpermissioned];
  .z.m.log[`info][`gateway;"initialised, backendtypes=",(", " sv string .z.m.backendtypes)];
  }
