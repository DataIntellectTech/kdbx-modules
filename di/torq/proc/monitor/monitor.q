/ di.torq.proc.monitor - scheduled checks against other processes; see monitor.md

cfg:use`di.util.cfg;
named:cfg`named;
astimespan:cfg`astimespan;
asyncutil:use`di.asyncutil;
html:use`di.html;
hbmod:use`di.torq.heartbeat;

opt:{[config;k;dflt] $[k in key config;config k;dflt]};

/ root tables, handlers, hooks and timer jobs are set up once
registered:0b;

/ signal if called before init
requireinit:{[ctx]
  if[not registered;
    '"di.torq.proc.monitor: ",string[ctx],": init must be called before any other function"];
  };

subscribedhandles:0 0Ni;

logmsgsubscriber:1b;
logmsgexcludetypes:`tickerplant`chainedtp`segmentedtp`segmentedchainedtp;

runid:0i;

/ --- root tables: at root for IPC clients, so module code reaches them by symbol only ---------

logmsgschema:([]time:`timestamp$();sym:`symbol$();proctype:`symbol$();host:`symbol$();loglevel:`symbol$();id:`symbol$();message:());

/ the last result of each check
checkstatusschema:(
  [checkid:`int$()]
  family:`symbol$();
  metric:`symbol$();
  process:`symbol$();
  lastrun:`timestamp$();
  nextrun:`timestamp$();
  status:`short$();              / 1 passed, 0 failed
  executiontime:`timespan$();    / on the target
  totaltime:`timespan$();        / execution plus network and queue time
  timerstatus:`short$();         / 1 if it ran within runtime
  running:`short$();
  result:());                    / error message

checkconfigschema:(
  [checkid:`int$()]
  family:`symbol$();
  metric:`symbol$();
  process:`symbol$();
  query:();                      / string
  resultchecker:();              / function name, as a string
  params:();                     / dictionary
  period:`timespan$();
  runtime:`timespan$();          / how long it should take
  active:`boolean$());

/ requests sent and their raw results
checktrackerschema:(
  [runid:`u#`int$()]
  sendtime:`timestamp$();
  receivetime:`timestamp$();
  executiontime:`timespan$();
  checkid:`int$();
  status:`short$();
  result:());

inittables:{[]
  @[`.;`logmsg;:;logmsgschema];
  @[`.;`checkstatus;:;checkstatusschema];
  @[`.;`checkconfig;:;checkconfigschema];
  @[`.;`checktracker;:;checktrackerschema];
  / placeholder row so result stays a general list
  `checktracker insert (0Ni;0Np;0Np;0Nn;0Ni;0Nh;());
  };

/ --- log message subscriptions ----------------------------------------------------------------

/ subscribe to logmsg on h; a failure is logged, not signalled
subscribe:{[h]
  .z.m.subscribedhandles,:h;
  @[h;(`.ps.subscribe;`logmsg;`);{[h;e] .z.m.log[`error][`monitor;"failed to subscribe to logmsg on handle ",(string h),": ",e]}[h]];
  };

subscribenew:{[hs]
  / subscribe to new live handles in hs; a no-op while logmsgsubscriber is off
  if[not logmsgsubscriber;:()];
  subscribe each (hs where not null hs) except subscribedhandles;
  };

/ live handles to processes that publish logmsg; q-sql reads locals, not module names
livehandles:{[] x:logmsgexcludetypes;exec w from .servers.SERVERS where not null w,not proctype in x};

/ wraps .servers.connectcustom
connectcustom:{[f;connectiontab]
  .z.m.log[`info][`monitor;"created outgoing connections"];
  x:logmsgexcludetypes;
  subscribenew exec w from connectiontab where not proctype in x;
  f connectiontab;
  };

/ wraps .servers.addprocscustom: connect now, as servers only registers processes discovery reports
addprocscustom:{[f;connectiontab;procs]
  .z.m.log[`info][`monitor;"received process update from discovery service for process of type "," " sv string procs,()];
  .servers.retry[];
  subscribenew livehandles[];
  f[connectiontab;procs];
  };

/ wraps root upd: logmsg rows are kept, and both tables are pushed to the web page; heartbeats after the
/ previous upd stores them
upd:{[f;t;x]
  if[t=`logmsg;`logmsg insert x];
  f[t;x];
  if[t=`heartbeat;pushheartbeat x];
  if[t=`logmsg;(html`pub)[`logmsg;x];(html`pub)[`lmchart;lmchart[]]];
  };

/ --- check config ----------------------------------------------------------------------------

/ one row per process in a row's process list
duplicateconfig:{[t] @[t where count each t`process;`process;:;raze t`process]};

/ read the pipe-delimited check csv; a missing file, or one missing columns, is logged and leaves no checks
/ (TorQ signalled on missing columns, stopping start-up)
readmonitoringconfig:{[file]
  .z.m.log[`info][`readconfig;"reading monitoring config from ",string file:hsym file];
  if[()~key file;:.z.m.log[`error][`readconfig;"failed to load monitoring configuration file: ",(string file)," not found"]];
  c:.[0:;(("SS****NN";enlist"|");file);{.z.m.log[`error][`readconfig;"failed to load monitoring configuration file: ",x]}];
  if[not 98h=type c;:()];
  if[count m:(cols[checkconfigschema] except `checkid`active) except cols c;
    :.z.m.log[`error][`readconfig;"failed to load monitoring configuration file: missing column(s) ",", " sv string m]];
  p:parseparams'[c`params;til count c];
  if[not all 99h=type each p;
    .z.m.log[`error][`readconfig;"all param values must have type dictionary. Values at lines ",(", " sv string 2+where not 99h=type each p)," do not"]];
  addconfig duplicateconfig update params:p,process:`$";" vs/: process from c;
  };

/ parse data row i's params; a failure is logged with its csv line, the header being line 1 (TorQ gave the 0-based row)
parseparams:{[s;i]
  @[value;s;{[s;i;e]
    .z.m.log[`error][`readconfig;"failed to parse param value from config file at line ",(string i+2)," with definition ",s,": ",e]}[s;i]]
  };

/ 0b if file is null or absent; signals if it cannot be read
readstoredconfig:{[file]
  if[null file;
    .z.m.log[`info][`readconfig;"supplied stored config file location is null: not attempting to read stored config"];
    :0b];
  if[()~key file:hsym file;
    .z.m.log[`info][`readconfig;"could not find storedconfig file at ",string file];
    :0b];
  .z.m.log[`info][`readconfig;"reading stored config file from ",string file];
  @[{addconfig get x};file;{'"failed to read stored config file: ",x}];
  1b
  };

/ a null file is skipped
saveconfig:{[file]
  if[null file;:()];
  .z.m.log[`info][`saveconfig;"saving stored config to ",string file:hsym file];
  .[set;(file;get`checkconfig);{'"failed to write config file to ",(string x),": ",y}file];
  };

/ the stored config if there is one, otherwise the csv
initcheck:{[]
  if[not readstoredconfig storedconfig;readmonitoringconfig configcsv];
  };

/ add checks and seed their status rows; checkid and active are filled when absent
addconfig:{[x]
  nextcheckid:1i+0i|exec max checkid from `checkconfig;
  if[not `checkid in cols x;x:update checkid:nextcheckid+til count x from x];
  if[not `active in cols x;x:update active:1b from x];
  x:`checkid xkey (cols get`checkconfig)#0!x;
  `checkconfig upsert x;
  `checkstatus upsert select
      checkid,family,metric,process,lastrun:0Np,nextrun:.z.p,status:0Nh,executiontime:0Nn,totaltime:0Nn,
      timerstatus:0Nh,running:0Nh,result:(count process)#()
    from x;
  };

/ add one check from a dictionary, validating its keys and types; a check already on the same family, metric and process is refused (TorQ ran both)
addcheck:{[checkdict]
  requireinit[`addcheck];
  if[not 99h=type checkdict;'"input must be a dictionary"];
  if[not all (req:`family`metric`process`query`resultchecker`params`period`runtime) in key checkdict;
    '"not all required dictionary keys supplied; missing ",.Q.s1 req except key checkdict];
  if[not 11h=type checkdict`family`metric`process;'"keys family, metric, process must have type symbol"];
  if[not all 10h=type each checkdict`query`resultchecker;'"keys query, resultchecker must have type char array (string)"];
  if[not all 16h=type checkdict`period`runtime;'"keys period, runtime must have type timespan"];
  if[not 99h=type checkdict`params;'"key params must have type dictionary"];
  if[count d:exec checkid from `checkconfig where family=checkdict`family,metric=checkdict`metric,process=checkdict`process;
    '"a check with this family, metric and process already exists: checkid ",string first d];
  addconfig enlist req#checkdict;
  };

/ copy check cid to run on newproc
copyconfig:{[cid;newproc]
  requireinit[`copyconfig];
  if[not cid in exec checkid from `checkconfig;'"supplied checkid doesn't exist in checkconfig table"];
  addcheck update process:newproc from delete checkid from exec from `checkconfig where checkid=cid;
  };

/ set whether check cid runs
togglecheck:{[cid;status]
  if[not cid in exec checkid from `checkconfig;'"checkid ",(string cid)," doesn't exist"];
  update active:status from `checkconfig where checkid=cid;
  };

disablecheck:{[cid] requireinit[`disablecheck]; togglecheck[cid;0b]};
enablecheck:{[cid] requireinit[`enablecheck]; togglecheck[cid;1b]};

/ set one params value; the key must exist and the type must match
updateconfig:{[cid;paramkey;newval]
  requireinit[`updateconfig];
  if[not cid in exec checkid from `checkconfig;'"supplied checkid doesn't exist in checkconfig table"];
  if[not paramkey in key current:(get`checkconfig)[cid;`params];
    '"supplied paramkey does not exist in params for checkid ",string cid];
  if[not type[newval]=type current paramkey;
    '"supplied value type ",(string type newval)," doesn't match current type ",string type current paramkey];
  .[`checkconfig;(cid;`params;paramkey);:;newval];
  };

/ replace params unchecked
forceconfig:{[cid;newconfig]
  requireinit[`forceconfig];
  if[not cid in exec checkid from `checkconfig;'"supplied checkid doesn't exist in checkconfig table"];
  if[not 99h=type newconfig;'"new supplied config must be of type dictionary"];
  .[`checkconfig;(cid;`params);:;newconfig];
  };

/ updateconfig on the first check with family f and metric m
updateconfigfammet:{[f;m;paramkey;newval]
  requireinit[`updateconfigfammet];
  if[0=count cid:exec checkid from `checkconfig where family=f,metric=m;
    '"family and metric combination doesn't exist in checkconfig table"];
  updateconfig[first cid;paramkey;newval];
  };

/ --- running checks --------------------------------------------------------------------------

/ live handle to procname pn, or null
gethandle:{[pn] exec first w from .servers.SERVERS where procname=pn,not null w};

/ evaluated on the target
remotecheck:{[q;id]
  start:.z.p;
  (`runid`executiontime!(id;.z.p-start)),`status`result!@[{(1h;value x)};q;{(0h;x)}]
  };

/ fail without sending; retried after lagtime (TorQ retried every checkinginterval after the first timeout)
nohandle:{[c]
  .z.m.log[`warn][`runcheck;"no handle connection to ",(string c`process)," for checkid ",string c`checkid];
  `checkstatus upsert (enlist[`checkid]!enlist c`checkid),
    `status`timerstatus`running`result`nextrun!(0h;0h;0h;"no handle connection";.z.p+lagtime);
  };

/ send a checkconfig row; the result posts back to checkresulthandler
runcheck:{[c]
  .z.m.runid+:1i;
  if[null h:gethandle c`process;:nohandle c];
  / postback takes a list of handles
  (asyncutil`postback)[enlist h;(remotecheck;(c`query;c`params);runid);`checkresulthandler];
  `checktracker insert (runid;.z.p;0Np;0Nn;c`checkid;0Nh;());
  update running:1h from `checkstatus where checkid=c`checkid;
  };

/ send active checks that are due and not running
runnow:{[]
  due:exec checkid from `checkstatus where .z.p>nextrun,not running=1h;
  runcheck each 0!select from `checkconfig where active,checkid in due;
  };

/ fail checks still running n past nextrun; result says why (TorQ left the last run's result), and the retry is
/ after n (TorQ left nextrun past, so the check was resent and failed every tick, piling queries on a hung process)
checkruntime:{[n]
  update status:0h,timerstatus:0h,running:0h,result:(count i)#enlist "no result within lagtime",nextrun:.z.p+n
    from `checkstatus where running=1h,n<.z.p-nextrun;
  };

/ apply the check's resultchecker to a successful result
judge:{[conf;row]
  r:@[value;(conf`resultchecker;conf`params;row);{[row;e]
    `status`result!(0b;"failed to run result checker for runid ",(string row`runid)," and checkid ",(string row`checkid),": ",e)}[row]];
  if[not 99h=type r;r:`status`result!(0b;"resultchecker function did not return a dictionary")];
  row[`status]&:r`status;
  row[`result]:r`result;
  row
  };

/ the postback target
checkresulthandler:{[x]
  r:x`runid;
  / null runid would match the placeholder row
  if[(null r) or not r in exec runid from `checktracker;:.z.m.log[`warn][`checkresult;"ignoring result for untracked runid ",string r]];
  row:((enlist`runid)#x),((get`checktracker) x`runid),(enlist[`receivetime]!enlist .z.p),`executiontime`status`result#x;
  `checktracker upsert row;
  conf:(get`checkconfig) row`checkid;
  if[x`status;row:judge[conf;row]];
  if[not x`status;row[`result]:"request failed on remote server: ",x`result];
  `checkstatus upsert (enlist[`checkid]!enlist row`checkid),((get`checkstatus) row`checkid),
    `lastrun`nextrun`status`executiontime`totaltime`timerstatus`running`result!(row`sendtime;.z.p+conf`period;row`status;
      row`executiontime;row[`receivetime]-row`sendtime;`short$conf[`runtime]>row`executiontime;0h;row`result);
  };

cleartracker:{[age] delete from `checktracker where age<.z.p-sendtime;};

/ --- status queries --------------------------------------------------------------------------

/ median network and queue time of checks that have returned, and whether it is under n; null and 0b if none has
/ (TorQ took the median over every check, and med sorts nulls first, so unanswered checks pulled it down)
timecheck:{[n]
  requireinit[`timecheck];
  select medtime,loadstatus:(not null medtime)&n>medtime from
    select medtime:`timespan$med t from select t:totaltime-executiontime from `checkstatus where not null totaltime
  };

/ status of checks c, or all if null
currentstatus:{[c]
  requireinit[`currentstatus];
  if[all null c;:select checkid,family,metric,process,status,timerstatus,running,result from `checkstatus];
  select checkid,family,metric,process,status,timerstatus,running,result from `checkstatus where checkid in c
  };

/ checkstatus for families f, or all if null, failures first
statusbyfam:{[f]
  requireinit[`statusbyfam];
  if[all null f;:`status`timerstatus xasc select from `checkstatus];
  `status`timerstatus xasc select from `checkstatus where family in f
  };

/ --- result checkers: named in the csv, resolved at root; f[params;resultrow] -> `status`result ---

/ result more or less than p`count, per p`cond
checkcount:{[p;r]
  if[`morethan=p`cond;
    if[p[`count]<r`result;:`status`result!(1h;"")];
    :`status`result!(0h;"variable ",(string p`varname)," has count of ",(string r`result)," but requires ",string p`count)];
  if[`lessthan=p`cond;
    if[p[`count]>r`result;:`status`result!(1h;"")];
    :`status`result!(0h;"variable ",(string p`varname)," has count of ",(string r`result)," but should be less than ",string p`count)];
  };

/ no subscriber queue longer than p`count
queuecheck:{[p;r]
  if[not count where any each r[`result]>p`count;:`status`result!(1h;"")];
  `status`result!(0h;"There are slow subscribers to publisher that have message queues longer than ",string p`count)
  };

/ result true or false, per p`cond
truefalse:{[p;r]
  if[`true=p`cond;
    if[1b=r`result;:`status`result!(1h;"")];
    :`status`result!(0h;"variable ",(string p`varname)," is returning false, but should return true")];
  if[`false=p`cond;
    if[0b=r`result;:`status`result!(1h;"")];
    :`status`result!(0h;"variable ",(string p`varname)," is returning true, but should return false")];
  };

/ result equals p`result
resulttrue:{[p;r]
  if[r[`result]=p`result;:`status`result!(1h;"")];
  `status`result!(0h;"The variable ",(string p`varname)," is returning ",(string r`result)," but should be returning ",string p`result)
  };

/ --- web page: TorQ's monitor UI, served by di.html ------------------------------------------

/ heartbeats, errors and warnings first
hbdata:{[] 0!`error`warning xdesc (hbmod`gethb)[]};
/ the last 20 log messages, newest first
lmdata:{[] 0!`time xdesc -20 sublist get`logmsg};
/ error counts in 5 minute buckets
lmchart:{[] 0!select errcount:count i by 0D00:05 xbar time from `logmsg where loglevel=`ERR};
/ error counts in x minute buckets; 0 is 1
bucketlmchartdata:{[x] x:`minute$$[x=0;1;x];0!select errcount:count i by (0D00:00+x) xbar time from `logmsg where loglevel=`ERR};

/ the page's first call: subscribe it and send the three panels
start:{[x]
  (html`wssub) each `heartbeat`logmsg`lmchart;
  :(html`dataformat)["start";`hbtable`lmtable`lmchart!(hbdata[];lmdata[];lmchart[])];
  };

/ the error chart in x minute buckets
bucketlmchart:{[x] (html`dataformat)["bucketlmchart";enlist bucketlmchartdata x]};

/ push heartbeat rows x to the page: as received if flagged, else the stored rows of their processes
pushheartbeat:{[x]
  h:(hbmod`gethb)[];
  (html`pub)[`heartbeat;$[all `warning`error in cols x;x;0!select from h where procname in x`procname]];
  };

/ processwarning and processerror: push the stored rows of newly flagged processes x
pushflagged:{[x] h:(hbmod`gethb)[];if[count x;(html`pub)[`heartbeat;0!select from h where procname in exec procname from x]];};

/ run after di.torq.heartbeat's init, which sets its hooks from config
sethbhooks:{[x] (hbmod`sethooks) `processwarning`processerror!(pushflagged;pushflagged);};

/ this module's directory
mark:{[]};
moddir:{[] f:first -3#value mark;(1+last where f="/")#f};

/ serve the page from dir and register what it subscribes to and calls; the root monitorui returns the page;
/ under di.torq it runs after heartbeat and permissions are wired
initui:{[dir;deps]
  (html`init)[enlist[`home]!enlist dir;`log`handlers#deps];
  (html`addtables)`heartbeat`logmsg`lmchart;
  (html`allow)[`start;start];
  (html`allow)[`bucketlmchart;bucketlmchart];
  @[`.;`monitorui;:;{[x] (html`readpagereplaceHP)"index.html"}];
  sethbhooks[];
  };

/ --- init ------------------------------------------------------------------------------------

/ called by name over IPC, as in TorQ
rootapi:`addcheck`copyconfig`disablecheck`enablecheck`updateconfig`forceconfig`updateconfigfammet,
  `currentstatus`statusbyfam`timecheck`checkresulthandler`checkcount`queuecheck`truefalse`resulttrue;

/ publish the api and wrap upd and the .servers hooks
publishroot:{[]
  {@[`.;x;:;.z.m x]} each rootapi;
  @[`.;`upd;:;upd@[value;`..upd;{{[t;x]}}]];
  set[`.servers.connectcustom;connectcustom@[value;`.servers.connectcustom;{{[x]}}]];
  set[`.servers.addprocscustom;addprocscustom@[value;`.servers.addprocscustom;{{[x;y]}}]];
  };

/ .z.pc and .z.exit handlers and the three timer jobs
registerjobs:{[deps]
  register:deps[`handlers]`register;
  register[`.z.pc;`;`monitor;0j;{if[x;.z.m.subscribedhandles:subscribedhandles except x]}];
  register[`.z.exit;`;`monitor;0j;{[x] saveconfig storedconfig}];
  addjob:deps[`timer]`addjob;
  addjob[`monitorrunnow;runnow;();runcheckinterval;2h;enlist[`description]!enlist "run the monitoring checks"];
  addjob[`monitorcheckruntime;checkruntime;lagtime;checkinginterval;2h;enlist[`description]!enlist "update status if running slow"];
  addjob[`monitorcleartracker;cleartracker;agecheck;cleartrackinterval;2h;enlist[`description]!enlist "delete rows if over certain age"];
  };

/ empty or null means no file
optpath:{[base;x] $[0=count s:$[-11h=type x;string x;x];`;hsym `$(cfg`resolvedir)[base;s]]};

init:{[config;deps]
  if[not 99h=type deps;'"di.torq.proc.monitor: deps must be a dict with `log`timer`handlers`servers keys"];
  if[not `log in key deps;'"di.torq.proc.monitor: log dependency is required - see di.util.log"];
  if[not `timer in key deps;'"di.torq.proc.monitor: timer dependency is required - see di.timer"];
  if[not `handlers in key deps;'"di.torq.proc.monitor: handlers dependency is required - see di.torq.handlers"];
  if[not `servers in key deps;'"di.torq.proc.monitor: servers dependency is required - see di.torq.servers"];
  if[registered;:deps[`log][`info][`init;"already initialised"]];
  / defaults match di/torq/settings/monitor.q
  .z.m.configcsv:optpath[(cfg`apphome)[];opt[config;`configcsv;"appconfig/monitorconfig.csv"]];
  .z.m.storedconfig:optpath[(cfg`datahome)[];opt[config;`configstored;""]];
  .z.m.runcheckinterval:named[`runcheckinterval;astimespan`second;opt[config;`runcheckinterval;0D00:00:05]];
  .z.m.checkinginterval:named[`checkinginterval;astimespan`second;opt[config;`checkinginterval;0D00:00:07]];
  .z.m.cleartrackinterval:named[`cleartrackinterval;astimespan`second;opt[config;`cleartrackinterval;0D01:00:00]];
  .z.m.agecheck:named[`agecheck;astimespan`second;opt[config;`agecheck;0D12:00:00]];
  .z.m.lagtime:named[`lagtime;astimespan`second;opt[config;`lagtime;0D00:01:00]];
  .z.m.logmsgsubscriber:named[`logmsgsubscriber;cfg`asbool;opt[config;`logmsgsubscriber;1b]];
  .z.m.logmsgexcludetypes:(cfg`astoklist)opt[config;`logmsgexcludetypes;logmsgexcludetypes];
  htmldir:$[count d:opt[config;`htmldir;""];(cfg`resolvedir)[(cfg`apphome)[];d];moddir[],"html"];
  / registered marks init done, for requireinit and a second init
  .z.m.log:deps`log;
  .z.m.registered:1b;
  inittables[];
  publishroot[];
  registerjobs deps;
  / after di.torq's permissions, which may own .z.ws
  $[100h<=type @[value;`.proc.addinitlist;0b];.proc.addinitlist(initui htmldir;deps);initui[htmldir;deps]];
  initcheck[];
  conns:(cfg`astoklist)opt[config;`connections;`ALL];
  (deps[`servers]`startup)[config,enlist[`connections]!enlist $[`ALL in conns;`ALL;conns]];
  subscribenew livehandles[];
  .z.m.log[`info][`init;"initialised, ",(string count get`checkconfig)," check(s), configcsv=",(string configcsv),
    ", logmsgsubscriber=",-3!logmsgsubscriber];
  };
