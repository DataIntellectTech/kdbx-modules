/ di.torq.proc.monitor - runs configurable checks against other processes and collects their log messages;
/ heartbeats are subscribed to and checked by di.torq.heartbeat; see monitor.md

/ shared config helpers - see di.util.cfg
cfg:use`di.util.cfg;
named:cfg`named;
astimespan:cfg`astimespan;

/ async query with a postback - see di.asyncutil
asyncutil:use`di.asyncutil;

opt:{[config;k;dflt] $[k in key config;config k;dflt]};

/ has init run? traps a read of .z.m.log, which only init sets
initialised:{[] @[{.z.m.log;1b};::;{[e] 0b}]};

/ signal if an exported function is called before init
requireinit:{[ctx]
  if[not initialised[];
    '"di.torq.proc.monitor: ",string[ctx],": init must be called before any other function"];
  };

/ root tables, handlers, hooks and timer jobs are set up once per process
registered:0b;

/ handles subscribed to for logmsg
subscribedhandles:0 0Ni;

/ whether to subscribe to logmsg; off until processes publish log messages
logmsgsubscriber:0b;

/ id of the last check request sent
runid:0i;

/ --- root tables -----------------------------------------------------------------------------
/ these live at root so IPC clients can query them; module code reaches them by symbol only

/ log messages published by other processes
logmsgschema:([]time:`timestamp$();sym:`symbol$();proctype:`symbol$();host:`symbol$();loglevel:`symbol$();id:`symbol$();message:());

/ the result of the last run of each check
checkstatusschema:(
  [checkid:`int$()]
  family:`symbol$();             / the family of checks
  metric:`symbol$();             / the specific check
  process:`symbol$();            / the process it runs on
  lastrun:`timestamp$();         / when it last ran
  nextrun:`timestamp$();         / when it next runs
  status:`short$();              / 1 passed, 0 failed
  executiontime:`timespan$();    / time the query took on the target
  totaltime:`timespan$();        / execution plus network and queue time
  timerstatus:`short$();         / 1 if it ran within its runtime
  running:`short$();             / 1 while a request is in flight
  result:());                    / error message

/ the checks to run
checkconfigschema:(
  [checkid:`int$()]
  family:`symbol$();             / the family of checks
  metric:`symbol$();             / the specific check
  process:`symbol$();            / the process it runs on
  query:();                      / query to run, as a string
  resultchecker:();              / name of the function that judges the result, as a string
  params:();                     / dictionary passed to the query and the resultchecker
  period:`timespan$();           / how often to run it
  runtime:`timespan$();          / how long it should take
  active:`boolean$());           / whether it runs

/ check requests in flight or recently returned
checktrackerschema:(
  [runid:`u#`int$()]
  sendtime:`timestamp$();        / when the request was sent
  receivetime:`timestamp$();     / when the result came back
  executiontime:`timespan$();    / time the query took on the target
  checkid:`int$();               / the check that was run
  status:`short$();              / 1 succeeded, 0 failed
  result:());                    / the result

/ create the root tables
inittables:{[]
  @[`.;`logmsg;:;logmsgschema];
  @[`.;`checkstatus;:;checkstatusschema];
  @[`.;`checkconfig;:;checkconfigschema];
  @[`.;`checktracker;:;checktrackerschema];
  / a placeholder row so the result column does not take the type of the first result
  `checktracker insert (0Ni;0Np;0Np;0Nn;0Ni;0Nh;());
  };

/ --- log message subscriptions ----------------------------------------------------------------

/ subscribe to logmsg on handle h; a failure is logged
subscribe:{[h]
  .z.m.subscribedhandles,:h;
  @[h;(`.ps.subscribe;`logmsg;`);{[h;e] .z.m.log[`error][`monitor;"failed to subscribe to logmsg on handle ",(string h),": ",e]}[h]];
  };

subscribenew:{[hs]
  / subscribe to logmsg on each live handle in hs not already subscribed to, if logmsgsubscriber is on
  if[not logmsgsubscriber;:()];
  subscribe each (hs where not null hs) except subscribedhandles;
  };

/ every live connection
livehandles:{[] exec w from .servers.SERVERS where not null w};

/ the .servers.connectcustom wrap: subscribe to newly connected processes, then run the wrapped hook
connectcustom:{[f;connectiontab]
  .z.m.log[`info][`monitor;"created outgoing connections"];
  subscribenew connectiontab`w;
  f connectiontab;
  };

/ the .servers.addprocscustom wrap: connect to processes discovery reports, subscribe to them, then run the wrapped hook
addprocscustom:{[f;connectiontab;procs]
  .z.m.log[`info][`monitor;"received process update from discovery service for process of type "," " sv string procs,()];
  .servers.retry[];
  subscribenew livehandles[];
  f[connectiontab;procs];
  };

/ the root upd wrap: store logmsg rows, then run the wrapped upd
upd:{[f;t;x]
  if[t=`logmsg;`logmsg insert x];
  f[t;x];
  };

/ --- check config ----------------------------------------------------------------------------

/ one row per process for rows whose process column lists several
duplicateconfig:{[t] @[t where count each t`process;`process;:;raze t`process]};

/ read the check csv (pipe delimited); a missing file is logged and leaves no checks
readmonitoringconfig:{[file]
  .z.m.log[`info][`readconfig;"reading monitoring config from ",string file:hsym file];
  if[()~key file;:.z.m.log[`error][`readconfig;"failed to load monitoring configuration file: ",(string file)," not found"]];
  c:.[0:;(("SS****NN";enlist"|");file);{.z.m.log[`error][`readconfig;"failed to load monitoring configuration file: ",x]}];
  if[not 98h=type c;:()];
  p:parseparams'[c`params;til count c];
  if[not all 99h=type each p;
    .z.m.log[`error][`readconfig;"all param values must have type dictionary. Values at rows ",(.Q.s1 where not 99h=type each p)," do not"]];
  addconfig duplicateconfig update params:p,process:`$";" vs/: process from c;
  };

/ the params value of csv row i; a value that does not parse is logged
parseparams:{[s;i]
  @[value;s;{[s;i;e]
    .z.m.log[`error][`readconfig;"failed to parse param value from config file at row ",(string i)," with definition ",s,": ",e]}[s;i]]
  };

/ read a stored checkconfig; 0b if file is null or absent, signals if it cannot be read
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

/ write checkconfig to file; a null file is skipped
saveconfig:{[file]
  if[null file;:()];
  .z.m.log[`info][`saveconfig;"saving stored config to ",string file:hsym file];
  .[set;(file;get`checkconfig);{'"failed to write config file to ",(string x),": ",y}file];
  };

/ load checks from the stored config if there is one, otherwise from the csv
initcheck:{[]
  if[not readstoredconfig storedconfig;readmonitoringconfig configcsv];
  };

/ add a table of checks to checkconfig and seed their checkstatus rows; checkid and active are filled when absent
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

/ add one check from a dictionary of family, metric, process, query, resultchecker, params, period and runtime
addcheck:{[checkdict]
  requireinit[`addcheck];
  if[not 99h=type checkdict;'"input must be a dictionary"];
  if[not all (req:`family`metric`process`query`resultchecker`params`period`runtime) in key checkdict;
    '"not all required dictionary keys supplied; missing ",.Q.s1 req except key checkdict];
  if[not 11h=type checkdict`family`metric`process;'"keys family, metric, process must have type symbol"];
  if[not all 10h=type each checkdict`query`resultchecker;'"keys query, resultchecker must have type char array (string)"];
  if[not all 16h=type checkdict`period`runtime;'"keys period, runtime must have type timespan"];
  if[not 99h=type checkdict`params;'"key params must have type dictionary"];
  addconfig enlist req#checkdict;
  };

/ add a copy of check cid that runs on process newproc
copyconfig:{[cid;newproc]
  requireinit[`copyconfig];
  if[not cid in exec checkid from `checkconfig;'"supplied checkid doesn't exist in checkconfig table"];
  addcheck update process:newproc from delete checkid from exec from `checkconfig where checkid=cid;
  };

/ set whether check cid is active
togglecheck:{[cid;status]
  requireinit[`togglecheck];
  if[not cid in exec checkid from `checkconfig;'"checkid ",(string cid)," doesn't exist"];
  update active:status from `checkconfig where checkid=cid;
  };

disablecheck:togglecheck[;0b];
enablecheck:togglecheck[;1b];

/ set one params value of check cid; the key must exist and the new value must have the same type
updateconfig:{[cid;paramkey;newval]
  requireinit[`updateconfig];
  if[not cid in exec checkid from `checkconfig;'"supplied checkid doesn't exist in checkconfig table"];
  if[not paramkey in key current:(get`checkconfig)[cid;`params];
    '"supplied paramkey does not exist in params for checkid ",string cid];
  if[not type[newval]=type current paramkey;
    '"supplied value type ",(string type newval)," doesn't match current type ",string type current paramkey];
  .[`checkconfig;(cid;`params;paramkey);:;newval];
  };

/ replace the whole params dictionary of check cid, without checking its keys or types
forceconfig:{[cid;newconfig]
  requireinit[`forceconfig];
  if[not cid in exec checkid from `checkconfig;'"supplied checkid doesn't exist in checkconfig table"];
  if[not 99h=type newconfig;'"new supplied config must be of type dictionary"];
  .[`checkconfig;(cid;`params);:;newconfig];
  };

/ updateconfig for the first check with family f and metric m
updateconfigfammet:{[f;m;paramkey;newval]
  requireinit[`updateconfigfammet];
  if[0=count cid:exec checkid from `checkconfig where family=f,metric=m;
    '"family and metric combination doesn't exist in checkconfig table"];
  updateconfig[first cid;paramkey;newval];
  };

/ --- running checks --------------------------------------------------------------------------

/ the live handle to the process named procname, or null
gethandle:{[pn] exec first w from .servers.SERVERS where procname=pn,not null w};

/ run on the target: evaluate the query with its params and return the run id, execution time, status and result
remotecheck:{[q;id]
  start:.z.p;
  (`runid`executiontime!(id;.z.p-start)),`status`result!@[{(1h;value x)};q;{(0h;x)}]
  };

/ record a check whose process has no connection; it is retried after lagtime, as TorQ's timeout of the unsent request did
nohandle:{[c]
  .z.m.log[`warn][`runcheck;"no handle connection to ",(string c`process)," for checkid ",string c`checkid];
  `checkstatus upsert (enlist[`checkid]!enlist c`checkid),
    `status`timerstatus`running`result`nextrun!(0h;0h;0h;"no handle connection";.z.p+lagtime);
  };

/ send one check, a checkconfig row, to its process; the result comes back to checkresulthandler
runcheck:{[c]
  .z.m.runid+:1i;
  if[null h:gethandle c`process;:nohandle c];
  / postback takes a list of handles
  (asyncutil`postback)[enlist h;(remotecheck;(c`query;c`params);runid);`checkresulthandler];
  `checktracker insert (runid;.z.p;0Np;0Nn;c`checkid;0Nh;());
  update running:1h from `checkstatus where checkid=c`checkid;
  };

/ run each active check that is due and not already running
runnow:{[]
  due:exec checkid from `checkstatus where .z.p>nextrun,not running=1h;
  runcheck each 0!select from `checkconfig where active,checkid in due;
  };

/ fail checks still running more than n past their nextrun
checkruntime:{[n]
  update status:0h,timerstatus:0h,running:0h from `checkstatus where running=1h,n<.z.p-nextrun;
  };

/ judge a successful result with the check's resultchecker; its status is and-ed in and its message replaces the result
judge:{[conf;row]
  r:@[value;(conf`resultchecker;conf`params;row);{[row;e]
    `status`result!(0b;"failed to run result checker for runid ",(string row`runid)," and checkid ",(string row`checkid),": ",e)}[row]];
  if[not 99h=type r;r:`status`result!(0b;"resultchecker function did not return a dictionary")];
  row[`status]&:r`status;
  row[`result]:r`result;
  row
  };

/ the postback target, published at root: store a returned result in checktracker and checkstatus
checkresulthandler:{[x]
  row:((enlist`runid)#x),((get`checktracker) x`runid),(enlist[`receivetime]!enlist .z.p),`executiontime`status`result#x;
  `checktracker upsert row;
  conf:(get`checkconfig) row`checkid;
  if[x`status;row:judge[conf;row]];
  if[not x`status;row[`result]:"request failed on remote server: ",x`result];
  `checkstatus upsert (enlist[`checkid]!enlist row`checkid),((get`checkstatus) row`checkid),
    `lastrun`nextrun`status`executiontime`totaltime`timerstatus`running`result!(row`sendtime;.z.p+conf`period;row`status;
      row`executiontime;row[`receivetime]-row`sendtime;`short$conf[`runtime]>row`executiontime;0h;row`result);
  };

/ delete checktracker rows sent more than age ago
cleartracker:{[age] delete from `checktracker where age<.z.p-sendtime;};

/ --- status queries --------------------------------------------------------------------------

/ the median network and queue time of the checks, and whether it is under n
timecheck:{[n]
  requireinit[`timecheck];
  select medtime,loadstatus:n>medtime from select medtime:`timespan$med totaltime-executiontime from `checkstatus
  };

/ the status of checks c, or of all checks if c is null
currentstatus:{[c]
  requireinit[`currentstatus];
  if[all null c;:select checkid,family,metric,process,status,timerstatus,running,result from `checkstatus];
  select checkid,family,metric,process,status,timerstatus,running,result from `checkstatus where checkid in c
  };

/ checkstatus for families f, or all, ordered by status then timerstatus
statusbyfam:{[f]
  requireinit[`statusbyfam];
  if[all null f;:`status`timerstatus xasc select from `checkstatus];
  `status`timerstatus xasc select from `checkstatus where family in f
  };

/ --- result checkers -------------------------------------------------------------------------
/ a check's resultchecker is a function name, resolved at root, taking p, the check's params, and r, the result row,
/ and returning `status`result!(status;message); these four are published at root

/ the result is more than or less than p`count, per p`cond
checkcount:{[p;r]
  if[`morethan=p`cond;
    if[p[`count]<r`result;:`status`result!(1h;"")];
    :`status`result!(0h;"variable ",(string p`varname)," has count of ",(string r`result)," but requires ",string p`count)];
  if[`lessthan=p`cond;
    if[p[`count]>r`result;:`status`result!(1h;"")];
    :`status`result!(0h;"variable ",(string p`varname)," has count of ",(string r`result)," but should be less than ",string p`count)];
  };

/ no subscriber queue is longer than p`count
queuecheck:{[p;r]
  if[not count where any each r[`result]>p`count;:`status`result!(1h;"")];
  `status`result!(0h;"There are slow subscribers to publisher that have message queues longer than ",string p`count)
  };

/ the result is true or false, per p`cond
truefalse:{[p;r]
  if[`true=p`cond;
    if[1b=r`result;:`status`result!(1h;"")];
    :`status`result!(0h;"variable ",(string p`varname),"is returning false, but should return true")];
  if[`false=p`cond;
    if[0b=r`result;:`status`result!(1h;"")];
    :`status`result!(0h;"variable ",(string p`varname),"is returning true, but should return false")];
  };

/ the result equals p`result
resulttrue:{[p;r]
  if[r[`result]=p`result;:`status`result!(1h;"")];
  `status`result!(0h;"The variable ",(string p`varname),"is returning ",(string r`result)," but should be returning ",string p`result)
  };

/ --- init ------------------------------------------------------------------------------------

/ the functions and tables IPC clients call by name, as in TorQ
rootapi:`addcheck`copyconfig`disablecheck`enablecheck`updateconfig`forceconfig`updateconfigfammet,
  `currentstatus`statusbyfam`timecheck`checkresulthandler`checkcount`queuecheck`truefalse`resulttrue;

/ publish the api at root, and wrap upd and the .servers connection hooks
publishroot:{[]
  {@[`.;x;:;.z.m x]} each rootapi;
  @[`.;`upd;:;upd@[value;`..upd;{{[t;x]}}]];
  set[`.servers.connectcustom;connectcustom@[value;`.servers.connectcustom;{{[x]}}]];
  set[`.servers.addprocscustom;addprocscustom@[value;`.servers.addprocscustom;{{[x;y]}}]];
  };

/ register the .z.pc and .z.exit handlers and the three timer jobs
registerjobs:{[deps]
  register:deps[`handlers]`register;
  register[`.z.pc;`;`monitor;0j;{if[x;.z.m.subscribedhandles:subscribedhandles except x]}];
  register[`.z.exit;`;`monitor;0j;{[x] saveconfig storedconfig}];
  addjob:deps[`timer]`addjob;
  addjob[`monitorrunnow;runnow;();runcheckinterval;2h;enlist[`description]!enlist "run the monitoring checks"];
  addjob[`monitorcheckruntime;checkruntime;lagtime;checkinginterval;2h;enlist[`description]!enlist "update status if running slow"];
  addjob[`monitorcleartracker;cleartracker;agecheck;cleartrackinterval;2h;enlist[`description]!enlist "delete rows if over certain age"];
  };

/ resolve a path setting under base; empty or null means no file
optpath:{[base;x] $[0=count s:$[-11h=type x;string x;x];`;hsym `$(cfg`resolvedir)[base;s]]};

init:{[config;deps]
  if[not 99h=type deps;'"di.torq.proc.monitor: deps must be a dict with `log`timer`handlers`servers keys"];
  if[not `log in key deps;'"di.torq.proc.monitor: log dependency is required - see di.util.log"];
  if[not `timer in key deps;'"di.torq.proc.monitor: timer dependency is required - see di.timer"];
  if[not `handlers in key deps;'"di.torq.proc.monitor: handlers dependency is required - see di.torq.handlers"];
  if[not `servers in key deps;'"di.torq.proc.monitor: servers dependency is required - see di.torq.servers"];
  .z.m.log:deps`log;
  / defaults match di/torq/settings/monitor.q
  .z.m.configcsv:optpath[(cfg`apphome)[];opt[config;`configcsv;"appconfig/monitorconfig.csv"]];
  .z.m.storedconfig:optpath[(cfg`datahome)[];opt[config;`configstored;""]];
  .z.m.runcheckinterval:named[`runcheckinterval;astimespan`second;opt[config;`runcheckinterval;0D00:00:05]];
  .z.m.checkinginterval:named[`checkinginterval;astimespan`second;opt[config;`checkinginterval;0D00:00:07]];
  .z.m.cleartrackinterval:named[`cleartrackinterval;astimespan`second;opt[config;`cleartrackinterval;0D01:00:00]];
  .z.m.agecheck:named[`agecheck;astimespan`second;opt[config;`agecheck;0D12:00:00]];
  .z.m.lagtime:named[`lagtime;astimespan`second;opt[config;`lagtime;0D00:01:00]];
  .z.m.logmsgsubscriber:named[`logmsgsubscriber;cfg`asbool;opt[config;`logmsgsubscriber;0b]];
  if[registered;:.z.m.log[`info][`init;"already initialised"]];
  .z.m.registered:1b;
  inittables[];
  publishroot[];
  registerjobs deps;
  initcheck[];
  / connect to every process, or the configured connections, and subscribe to their log messages if logmsgsubscriber is on
  conns:(cfg`astoklist)opt[config;`connections;`ALL];
  (deps[`servers]`startup)[config,enlist[`connections]!enlist $[`ALL in conns;`ALL;conns]];
  subscribenew livehandles[];
  .z.m.log[`info][`init;"initialised, ",(string count get`checkconfig)," check(s), configcsv=",(string configcsv),
    ", logmsgsubscriber=",-3!logmsgsubscriber];
  };
