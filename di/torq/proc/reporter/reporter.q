/ di.torq.proc.reporter - scheduled reports against processes or the gateway; see reporter.md

cfg:use`di.util.cfg;
named:cfg`named;
astimespan:cfg`astimespan;
asyncutil:use`di.asyncutil;
email:use`di.email;
os:use`di.os;

opt:{[config;k;dflt] $[k in key config;config k;dflt]};

/ root tables, handlers and timer jobs are set up once
registered:0b;

queryid:0j;

/ report job id -> end of its scheduling window, so stale jobs can be deleted
timerids:(`symbol$())!`timestamp$();

/ --- root tables: at root for IPC clients, so module code reaches them by symbol only ---------

reportsschema:([]
  name:`$();
  query:();
  resulthandler:();
  gateway:();
  joinfunction:();
  proctype:();
  procname:();
  start:`minute$();
  end:`minute$();
  period:`minute$();
  timeoutinterval:`timespan$();
  daysofweek:());

/ status: 1b once the run is finished, however it ended; stage says how: R running, C complete, E error, T timed out
querystatusschema:(
  [queryid:`u#`long$()]
  name:`symbol$();
  time:`timestamp$();
  servertype:();
  timeout:`timespan$();
  submittime:`timestamp$();
  returntime:`timestamp$();
  status:`boolean$();
  stage:`$());

querylogsschema:([]time:`timestamp$();queryid:`g#`long$();stage:`$();message:());

reporterprocessresultsschema:([]queryid:();time:`timestamp$();sym:`$();result:());

emailstatsschema:([procname:();alertname:()] lastsent:`timestamp$());

/ create the root tables, empty
inittables:{[]
  @[`.;`reports;:;reportsschema];
  @[`.;`querystatus;:;querystatusschema];
  @[`.;`querylogs;:;querylogsschema];
  @[`.;`reporterprocessresults;:;reporterprocessresultsschema];
  @[`.;`emailstats;:;emailstatsschema];
  };

/ --- report config ---------------------------------------------------------------------------

/ reports due today that have not yet ended; daysofweek uses date mod 7, so 0 is saturday
activereports:{[] select from (get`reports) where (.z.d mod 7) in/: daysofweek,end>.z.t};

nextqueryid:{[] .z.m.queryid+:1;queryid};

/ load and validate the pipe-delimited report csv into root reports; signals on a bad file, naming every problem
csvloader:{[file]
  t:@[{write[0;"Opening ",x;0b];("s**s*Ssuuun*";enlist "|") 0: hsym `$x};file;
    {[f;e] .z.m.log[`error][`csvloader;m:"failed to open ",f," : ",e];'m}[file]];
  if[count m:(cols get`reports) except cols t;'"The file (",file,") has incorrect layout: missing column(s) ",", " sv string m];
  / an unreadable daysofweek becomes null, so it is reported with the other null values
  t:update daysofweek:{@[value;x;0N]} each daysofweek,query:raze each query,proctype:raze each `$" " vs' string proctype from t;
  if[count e:csverrors t;'"File not loaded: ","; " sv e];
  `reports upsert t;
  write[0;"Loaded ",file;0b];
  };

/ "line n: msg" for each row where b is true; line 1 is the header
csvlines:{[b;msg] ("line ",/:string 2+where b),\:": ",msg};

/ each problem in a loaded csv as "line n: ..."
csverrors:{[t]
  sc:`query`resulthandler;
  e:raze {[t;c] csvlines[0=count each t c;"null value in ",string c]}[t] each sc;
  e,:raze {[t;c] csvlines[$[0h=type x:t c;any each null x;null x];"null value in ",string c]}[t] each
    cols[t] except sc,`joinfunction`gateway`procname;
  e,:csvlines[(1<count each t`proctype) and null t`gateway;"There cannot be more than 1 process types defined when gateway is null"];
  e,:csvlines[(not null t`gateway) and 0=count each t`joinfunction;"joinfunction cannot be null if gateway is not null"];
  e,raze {[t;c] csvlines[(0<count each t c) and not {@[{parse x;1b};x;0b]} each t c;(string c)," does not parse"]}[t] each sc
  };

/ log each report whose resulthandler names a function not defined at root
checkhandlers:{[]
  r:get`reports;
  h:{[s] p:@[parse;s;{[e] `}]; $[-11h=type p;p;(0h=type p) and -11h=type first p;first p;`]} each r`resulthandler;
  bad:where (not null h) and not {[f] @[{get x;1b};f;0b]} each h;
  {[n;f] .z.m.log[`error][`checkhandlers;"report ",(string n),": resulthandler ",(string f)," is not defined"]}'[r[`name] bad;h bad];
  };

/ --- scheduling ------------------------------------------------------------------------------

/ daily: drop finished report jobs and schedule today's reports; each is trapped so one bad row does not stop the rest
datecheck:{[]
  flushtimer[];
  {[r] @[runreport;r;{[n;e] write[0;"Failed to schedule report ",(string n),": ",e;1b]}[r`name]]} each 0!activereports[];
  };

/ the first slot start + k*period before end and at or after curr, as a timestamp today; null if none is
/ left, so a report never runs at end (see reporter.md); start when period is zero
nextperiod:{[start;end;period;curr]
  `timestamp$.z.d+$[0=period;start;first d where (d:start+period*til ceiling (end-start)%period)>=`time$curr]
  };

/ schedule one reports row on the timer for today
runreport:{[r]
  if[not count r;:()];
  if[@[{not (all (cols get`reports) in cols x) and 99h=type x};r;1b];
    .z.m.log[`error][`runreport;e:"Parameter must be a table and have the correct column layout"];'e];
  id:`$"reporter.",string r`name;
  if[id in key timerids;:()];
  fp:(r`name;r`query;r`proctype;r`procname;r`timeoutinterval;r`gateway);
  endts:`timestamp$.z.d+r`end;
  startts:`timestamp$.z.d+r`start;
  if[endts<.z.p;:write[0;"Cannot schedule report.  Report end time (",(string endts),") has already passed";0b]];
  jobdesc:enlist[`description]!enlist "Reporter - ",string r`name;
  / start equal to end runs once at start
  if[startts=endts;
    (.z.m.timer`addjob)[id;send;fp;0D00:00:01;1h;jobdesc,`startattime`maxruns!(startts;1i)];
    .z.m.timerids[id]:startts;
    :()];
  / first run at the next slot (TorQ used st-p, so a report scheduled before its window ran one period early);
  / mode 3 reschedules from each run's end, so no run lands exactly on end - see reporter.md
  p:`timespan$r`period;
  st:nextperiod[r`start;r`end;r`period;] $[.z.p within startts,endts;.z.p;startts];
  / no slot before end is left today, e.g. started at 09:50 for 09:00-10:00 every 15m
  if[null st;:write[0;"Not scheduling report ",(string r`name),": no run left in today's window";0b]];
  (.z.m.timer`addjob)[id;send;fp;p;3h;jobdesc,`startattime`maxtime!(st;endts)];
  .z.m.timerids[id]:endts;
  };

/ delete report jobs whose window has ended
flushtimer:{[]
  flushing:where timerids<.z.p;
  if[count flushing;
    write[0;"Flushing ",(string count flushing)," timers. ",(string count[timerids]-count flushing)," still active.";0b]];
  (.z.m.timer`deletejobs) flushing;
  .z.m.timerids:(key[timerids] except flushing)#timerids;
  };

/ --- running reports -------------------------------------------------------------------------

/ evaluated on the target; procname and proctype are the target's, filled in by the reporter
wrapper:{[nm;query;qid;pn;pt]
  `queryid`time`name`procname`proctype`result!(qid;.z.p;nm;pn;pt;@[value;query;{"error: ",x}])
  };

wrappercols:`queryid`time`name`procname`proctype`result;

/ evaluated on the gateway; the gateway posts the result back to pb with this query info
gwwrapper:{[nm;query;qid;procs;jf;pb;pn;pt]
  .gw.asyncexecjpt[query;procs;jf;(pb;`queryid`time`name`procname`proctype!(qid;.z.p;nm;pn;pt));0Wn]
  };

/ timer job: send a report with a new query id, returned; a failure marks the query errored
send:{[nm;query;proct;procn;timeout;gateway]
  / not while this report's previous run is still running; returns null
  if[count select from (0!get`querystatus) where name=nm,stage=`R,not status;
    write[0;"Not running report ",(string nm),": its previous run is still running";0b];
    :0N];
  qid:nextqueryid[];
  .[sendinner;(nm;query;proct;procn;timeout;qid;gateway);{[qid;e] write[qid;"Error calling the sendinner function : ",e;1b]}[qid]];
  qid
  };

/ send report nm now, whatever its window or day; returns its query id, or null if its previous run is still running
runreportnow:{[nm]
  if[not count r:select name,query,proctype,procname,timeoutinterval,gateway from (get`reports) where name=nm;
    '"di.torq.proc.reporter: no report named ",string nm];
  send . value first r
  };

/ with a gateway, procn names the gateway and proct the types it queries; otherwise proct is the target type
sendinner:{[nm;query;proct;procn;timeout;qid;gateway]
  typetoquery:(first proct)^gateway;
  `querystatus upsert (qid;nm;.z.p;typetoquery;timeout;0Np;0Np;0b;`R);
  srv:$[null procn;
    select from .servers.SERVERS where proctype=typetoquery;
    select from .servers.SERVERS where proctype=typetoquery,procname=procn];
  if[not count srv;
    finishquery[0b;qid];
    .z.m.log[`error][`sendinner;e:"process with proctype=",(string typetoquery)," and procname=",(string procn),
      " does not exist and is not in .servers.SERVERS"];
    'e];
  hd:$[null procn;(.z.m.servers`gethandlebytype)[typetoquery;`any];exec first w from srv where not null w];
  if[null hd;.z.m.log[`error][`sendinner;e:"Attempted to run report ",(string nm)," but process not available: ",string typetoquery^procn];'e];
  target:first select procname,proctype from .servers.SERVERS where w=hd;
  $[null gateway;senddirect;sendgateway][nm;query;proct;procn;qid;hd;target];
  update submittime:.z.p from `querystatus where queryid in qid;
  };

/ send the query to the target on handle hd, which posts the result back to postback
senddirect:{[nm;query;proct;procn;qid;hd;target]
  write[qid;"Running report: ",(string nm)," against ",$[null procn;"proctype : ",string first proct;"procname : ",string procn],
    " on handle: ",string hd;0b];
  sent:(asyncutil`postback)[enlist hd;(wrapper;nm;query;qid;target`procname;target`proctype);`postback];
  if[not 1h=type sent;'last sent];
  };

/ send the query to the gateway on handle hd, which runs it on each of proct and posts the joined result back to gwpostback
sendgateway:{[nm;query;proct;procn;qid;hd;target]
  jf:value first exec joinfunction from (get`reports) where name=nm;
  write[qid;"Running report: ",(string nm)," against proctypes: ",(" " sv string proct)," on a gateway: ",(string (target`proctype)^procn),
    " on handle: ",string hd;0b];
  @[neg hd;(gwwrapper;nm;query;qid;proct;jf;`gwpostback;target`procname;target`proctype);
    {.z.m.log[`error][`sendinner;e:"Asynchronous query to gateway failed: ",x];'e}];
  };

/ fail queries still running past their timeout
checktimeout:{[]
  timedout:select queryid,timeout from (0!get`querystatus) where not timeout=0Wn,.z.p>time+timeout,not status;
  if[not count timedout;:()];
  qid:timedout`queryid;
  finishquery[0b;qid];
  updatestage[qid;`T;.z.p];
  {write[x`queryid;"Exceeded specified timeout value: ",string `time$x`timeout;0b]} each timedout;
  };

/ mark queries finished (status 1b); returned 1b when a result came back, which sets returntime, 0b on a timeout
finishquery:{[returned;qids]
  $[returned;
    update time:.z.p,returntime:.z.p,status:1b from `querystatus where queryid in qids;
    update time:.z.p,status:1b from `querystatus where queryid in qids];
  };

/ set the stage of the queries in qid; one already errored keeps E (TorQ decided from the first query only)
updatestage:{[qid;stg;ts] update time:ts,stage:stg from `querystatus where queryid in qid,not stage=`E};

/ the postback target for direct queries
postback:{[result] @[postbackinner;result;{[qid;e] write[qid;e;1b]}[result`queryid]]};

/ check a result, run its report's resulthandler and mark the query complete; signals on a bad result
postbackinner:{[result]
  qid:result`queryid;
  res:result`result;
  / a timed-out query stays timed out and its handler is not run
  if[`T~first exec stage from (get`querystatus) where queryid=qid;:write[qid;"Result received after the query timed out; ignored";0b]];
  write[qid;"Received result";0b];
  if[10h=type res;
    if["error:"~6#res;
      finishquery[1b;qid];
      .z.m.log[`error][`postbackinner;e:"Query execution failed on remote process ",(string result`procname),": ",7_res];
      'e]];
  dictkeys:@[cols;result;{.z.m.log[`error][`postbackinner;e:"Result is not a dictionary"];'e}];
  / extra keys are allowed; TorQ only rejected a result missing every key
  if[count m:wrappercols except dictkeys;
    .z.m.log[`error][`postbackinner;e:"Result is missing key(s): ",", " sv string m];'e];
  finishquery[1b;qid];
  if[count rh:first exec resulthandler from (get`reports) where name in result`name;
    write[qid;"Running resulthandler";0b];
    .[{[x;y] (value x)@y;};(rh;result);{.z.m.log[`error][`postbackinner;e:"Resulthandler failed: ",x];'e}]];
  updatestage[qid;`C;.z.p];
  / a handler that logged a failure (e.g. a failed email) leaves the run E
  write[qid;"Finished report",$[`E~first exec stage from (get`querystatus) where queryid=qid;" with errors";""];0b];
  };

/ the postback target for gateway queries
gwpostback:{[queryinfo;query;result] postback queryinfo,enlist[`result]!enlist result};

/ --- query log -------------------------------------------------------------------------------

/ log a querylogs row for qid, 0 for the reporter itself; err marks the query errored
write:{[qid;msg;err]
  if[err;updatestage[qid;`E;.z.p];.z.m.log[`error][`reporter;msg]];
  stg:$[qid=0;`S;first exec stage from (get`querystatus) where queryid in qid];
  if[writetostdout;.z.m.log[`info][`reporter;format[qid;(string stg),"|",msg]]];
  `querylogs upsert ([]time:.z.p;queryid:qid;stage:stg;message:enlist raze msg);
  / an optional root writecustom[qid;msg;err], as in TorQ
  if[100h<=type f:@[value;`..writecustom;0b];f[qid;msg;err]];
  };

format:{[qid;msg] raze (string .z.p),"|",(string qid),"|",msg};

/ drop querylogs rows, and finished querystatus rows, older than age; a running query is kept
flushquerylogs:{[age]
  cutoff:.z.p-age;
  n:count select from (get`querylogs) where time<=cutoff;
  write[0;"Flushing ",(string n)," records. ",(string count[get`querylogs]-n)," remaining.";0b];
  delete from `querylogs where time<=cutoff;
  / TorQ never cleared querystatus, so it grew by a row per run until a restart
  delete from `querystatus where status,time<=cutoff;
  };

/ --- result handlers: named in the csv, resolved at root; each takes the result dictionary last --------

/ current date and time as YYYY_MM_DD_HH_MM_SS_mmm
dtsuffix:{[] enlist ssr[;;"_"]/["_" sv string (.z.d;.z.t);".:"]};

/ email data`result`messages to recipients, at most once per period per process and alert
emailalert:{[period;recipients;data]
  lasttime:0p^exec first lastsent from (0!get`emailstats) where procname=data`procname,alertname=data`name;
  result:data`result;
  if[not count result;:write[data`queryid;"emailalert: nothing to email";0b]];
  if[period>.z.p-lasttime;:write[data`queryid;"emailalert: data available to email but previous email was too soon";0b]];
  subject:"Process [",(string data`procname),"] has triggered an alert [",(string data`name),"]";
  write[data`queryid;"emailalert: sending warning email";0b];
  / di.email escapes text not starting with "<"; the checks build html
  res:(email`senddefault)`to`subject`body!(`$recipients;subject;{"<div>",x,"</div>"} each result`messages);
  if[-1=res;:write[data`queryid;"emailalert: email is disabled, alert not sent: ",string data`name;0b]];
  if[not res;:write[data`queryid;"emailalert: failed to send email alert: ",string data`name;1b]];
  / recorded only once sent, so a failed send is retried on the next run (TorQ recorded it before sending)
  `emailstats upsert (data`procname;data`name;.z.p);
  write[data`queryid;"emailalert: sent email alert for alert: ",string data`name;0b];
  };

/ write data`result to a temporary file, email it to recipients, then delete the file
emailreport:{[temppath;recipients;filename;filetype;data]
  filepath:writetofile[temppath;filename;filetype;data;""];
  subject:"Report '",(string data`name),"' has been generated by TorQ [",(string .z.d),"]";
  body:"A report has been generated by TorQ. Please see the attached file for the results.";
  write[data`queryid;"emailreport: sending email with attached report";0b];
  res:(email`senddefault)`to`subject`body`attachments!(`$recipients;subject;enlist body;filepath);
  if[-1=res;write[data`queryid;"emailreport: email is disabled, report not sent";0b]];
  if[0b~res;write[data`queryid;"emailreport: failed to send email";1b]];
  write[data`queryid;"emailreport: cleaning up temporary report file: ",string filepath;0b];
  (os`del) filepath;
  };

/ nested non-char list columns as space-separated strings
stringnestedlists:{[res]
  nestedtypes:upper .Q.t except " c";
  if[not count c:exec c from meta res where t in nestedtypes;:res];
  / for each column c: update c:{" " sv string x} each c from t
  {[t;c] ![t;();0b;(enlist c)!enlist ((';{" " sv string x});c)]}/[res;c]
  };

/ write data`result to path,filename_procname[suffix].filetype, filetype a key of .h.tx; returns the file
writetofile:{[path;filename;filetype;data;suffix]
  if[not (ty:`$filetype) in key .h.tx;write[data`queryid;"writetofile: filetype parameter not found in .h.tx";1b]];
  res:stringnestedlists data`result;
  filepath:`$path,("_" sv (filename;string data`procname),$[count suffix;suffix;()]),".",filetype;
  .[{hsym[x] 0:.h.tx[y;z]};(filepath;ty;res);{[data;e] write[data`queryid;"writetofile: ",e;1b]}[data]];
  filepath
  };

writetofiletype:{[path;filename;filetype;data] writetofile[path;filename;filetype;data;dtsuffix[]]};

/ append data`result to the splayed table file under path, enumerated against path
writetosplayed:{[path;file;data]
  tab:stringnestedlists data`result;
  .[{[h;t;d] h:hsym `$h; (` sv .Q.par[h;`;`$t],`) upsert .Q.en[h;0!d]};
    (path;file;tab);
    {[data;e] write[data`queryid;"writetosplayed: ",e;1b]}[data]];
  };

/ publish the result as a reporterprocessresults row
publishresult:{[result]
  data:([]queryid:enlist result`queryid;time:.z.p;sym:result`name;result:enlist result);
  .[.ps.publish;(`reporterprocessresults;data);{'"Failed to publish: ",x}];
  };

/ --- init ------------------------------------------------------------------------------------

/ called by name over IPC or from the csv, as in TorQ
rootapi:`postback`gwpostback`runreportnow`emailalert`emailreport`writetofiletype`writetosplayed`publishresult;

/ add the reporter's own timer jobs: datecheck at midnight, checktimeout and flushquerylogs
registerjobs:{[]
  addjob:.z.m.timer`addjob;
  addjob[`reporterdatecheck;datecheck;();1D;1h;`startattime`description!(`timestamp$.z.d;
    "Reporter - datecheck runs each day at midnight and schedules timers if they are needed on the current day")];
  addjob[`reportercheckouttime;checktimeout;();0D00:00:05;3h;enlist[`description]!enlist "Reporter - cancel queries which have timed out"];
  addjob[`reporterflushquerylogs;flushquerylogs;flushqueryloginterval;0D00:02;3h;
    enlist[`description]!enlist "Reporter - flush querylogs table of data that is older than the parameter"];
  };

init:{[config;deps]
  if[not 99h=type deps;'"di.torq.proc.reporter: deps must be a dict with `log`timer`servers keys"];
  if[not `log in key deps;'"di.torq.proc.reporter: log dependency is required - see di.util.log"];
  if[not `timer in key deps;'"di.torq.proc.reporter: timer dependency is required - see di.timer"];
  if[not `servers in key deps;'"di.torq.proc.reporter: servers dependency is required - see di.torq.servers"];
  if[registered;:deps[`log][`info][`init;"already initialised"]];
  / defaults match di/torq/settings/reporter.q
  .z.m.inputcsv:(cfg`resolvedir)[(cfg`apphome)[];opt[config;`inputcsv;"appconfig/reporter.csv"]];
  .z.m.writetostdout:named[`writetostdout;cfg`asbool;opt[config;`writetostdout;1b]];
  .z.m.flushqueryloginterval:named[`flushqueryloginterval;astimespan`second;opt[config;`flushqueryloginterval;1D]];
  .z.m.log:deps`log;
  .z.m.timer:deps`timer;
  .z.m.servers:deps`servers;
  .z.m.registered:1b;
  inittables[];
  {@[`.;x;:;.z.m x]} each rootapi;
  emailconfig:opt[config;`email;()!()];
  (email`init)[$[99h=type emailconfig;emailconfig;()!()];enlist[`log]!enlist deps`log];
  / a bad csv stops the process with exit code 1 (TorQ exited 0)
  @[csvloader;inputcsv;{write[0;x;1b];exit 1}];
  / under di.torq, once the app code that may define handlers has loaded
  $[100h<=type @[value;`.proc.addinitlist;0b];.proc.addinitlist (checkhandlers;::);checkhandlers[]];
  registerjobs[];
  write[0;"Reporter Process Initialised";0b];
  datecheck[];
  conns:(cfg`astoklist)opt[config;`connections;`gateway`rdb`hdb];
  (.z.m.servers`startup)[config,enlist[`connections]!enlist conns];
  };
