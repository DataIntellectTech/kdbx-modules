/ query layer over the gateway: route a time-ranged request across time-partitioned backends,
/ build a per-backend query, scatter via di.asyncdispatch, then gather and reduce the results
/ getdata/getdatafull: typed, date-normalising, map-reducing; execquery: query string, caller joinfn

asyncdispatch:use`di.asyncdispatch;
serverselect:use`di.serverselect;

errorprefix:"error: ";

/ default coverage: one hdb over all time; override via init `partitions
defaultpartitions:([]servertype:enlist`hdb;coverfrom:enlist -0Wp;coverto:enlist 0Wp);

/ agg fn -> (components; reducefn): per-shard component columns (suffix ` is the output column,
/ else <out>__<suffix>) and the parse tree recombining them on the by-keys
compname:{[o;suffix] $[suffix~`;o;`$string[o],"__",string suffix]};
aggspecs:()!();
aggspecs[`count]:(enlist(`;{[c] (count;c)});                            {[cn] (sum;cn 0)});
aggspecs[`sum]:  (enlist(`;{[c] (sum;c)});                              {[cn] (sum;cn 0)});
aggspecs[`min]:  (enlist(`;{[c] (min;c)});                              {[cn] (min;cn 0)});
aggspecs[`max]:  (enlist(`;{[c] (max;c)});                              {[cn] (max;cn 0)});
aggspecs[`avg]:  (((`s;{[c] (sum;c)});(`n;{[c] (sum;(not;(null;c)))})); {[cn] ((%);(sum;cn 0);(sum;cn 1))});
aggspecs[`wavg]: (((`n;{[c] (sum;(*;c 0;c 1))});(`d;{[c] (sum;c 0)}));  {[cn] ((%);(sum;cn 0);(sum;cn 1))});
aggspecs[`vwap]: aggspecs`wavg;

/ one row per in-flight request; `mode is `getdata (map-reduce by/aggs) or `execquery (joinfn)
requestschema:([requestid:`u#`long$()]
  time:`timestamp$(); clienth:`int$(); remaining:`long$();
  mode:`symbol$(); by:(); aggs:(); joinfn:();
  postback:(); timeout:`timespan$();
  ordering:(); rowlimit:`long$();
  returntime:`timestamp$(); error:`boolean$(); sync:`boolean$());

/ --- internal helpers ---

normlog:{[logdict]
  / normalise an injected logger to a binary `info`warn`error {[c;m]} dict
  $[any `getlvl`sinks`fmts in key logdict;
    `info`warn`error!{[fn;c;m] fn[string[c],": ",m]}[;;]'[logdict`info`warn`error];
    logdict]
  };

raiseerror:{[ctx;msg] .z.m.log[`error][ctx;msg]; '"di.dataaccess: ",string[ctx],": ",msg};
getopt:{[deps;k;dflt] $[k in key deps;deps k;dflt]};

/ --- routing (which servertypes + sub-ranges cover [starttime;endtime]) ---

getrouting:{[starttime;endtime]
  active:exec distinct servertype from (.z.m.serverselect`getservers)[`servertype;`;()!()];
  parts:select from .z.m.partitions where servertype in active;
  shards:select servertype,rangestart:coverfrom|starttime,rangeend:coverto&endtime from parts;
  select from shards where rangestart<rangeend
  };

/ --- per-backend functional query building (the date-normalisation seam) ---

/ partitions as calendar days, the default for the roll
calendar:`getpartition`getpartitionstart!({[t] `date$t};{[d] `timestamp$d});

/ the roll: di.eodtime's getpartition and getpartitionstart, or calendar; set by init
eodtime:calendar;

/ whether a timestamp is finite: an open end keeps `date$
finite:{[t] (t>-0Wp) and t<0Wp};

/ the partition of a time, as the tickerplant rolls
partof:{[t] $[finite t;.z.m.eodtime[`getpartition] t;`date$t]};

/ the time expression the rdb derives `date from in a shard from rs to re: the time column, shifted by the roll
datesrc:{[tc;rs;re]
  / the shift takes a time in the shard to its partition's date: that date less the time the partition starts
  d:.z.m.eodtime[`getpartition] $[finite rs;rs;finite re;re;.z.p];
  :$[0D=s:(`timestamp$d)-.z.m.eodtime[`getpartitionstart] d;tc;(+;tc;s)];
  };

/ a by-column's per-servertype expression: `date is derived as `date$time on the rdb, ts the time expression from datesrc
byexpr:{[servertype;ts;pc;c] $[c=pc; $[servertype=`hdb; pc; ($;enlist`date;ts)]; c]};

buildshardquery:{[servertype;tab;by;aggd;rs;re;tc;pc]
  / where: time within the shard range, plus the date partition on the hdb
  wc:enlist (within;tc;(rs;re));
  if[(servertype=`hdb) and not tc~pc; wc:wc,enlist (within;pc;partof each (rs;re))];
  / no aggs -> plain row select (all cols), grouping ignored
  if[0=count aggd; :(?;tab;wc;0b;())];
  b:$[0=count by;0b;(by)!byexpr[servertype;datesrc[tc;rs;re];pc] each by];
  / expand each output col into its shard COMPONENT columns (compname!shardexpr), merge across cols
  a:(,/){[o;spec] cs:(aggspecs spec 0)0; (compname[o;]each cs[;0])!{[b;ic] b ic}[;spec 1]each cs[;1]}'[key aggd;value aggd];
  (?;tab;wc;b;a)
  };

filtertree:{[ce;cond]
  / one filter condition, (op;value) or (not;op;value), as a where-clause entry on column expression ce;
  / symbol values are enlisted so q reads them as values, not column names
  n:3=count cond;
  v:last cond;
  t:(cond n;ce;$[11h=abs type v;enlist v;v]);
  :$[n;(not;t);t];
  };

addoptions:{[servertype;ts;pc;colnames;filters;tree]
  / add getdata's filters and columns to a shard query from buildshardquery:
  /   select <colnames> from tab where <time>, <partition>, <filters>  (colnames only on a plain row select)
  / every condition on a filter column; a date column follows byexpr, ts the time expression from datesrc
  tree[2],:raze {[s;ts;pc;col;conds] filtertree[byexpr[s;ts;pc;col];] each conds}[servertype;ts;pc]'[key filters;value filters];
  if[(()~tree 4) and 0<count colnames;tree[4]:colnames!byexpr[servertype;ts;pc;] each colnames];
  :tree;
  };

/ --- string query building (the execquery entry point) ---

/ append the shard's time range to a flat qSQL query string as a within filter
buildstringshardquery:{[query;rangestart;rangeend]
  clause:(string .z.m.timecolumn)," within (",(string rangestart),";",(string rangeend),")";
  $[query like "*where*";query," , ",clause;query," where ",clause]
  };

/ --- shard accumulation + reduce ---

shardresult:{[reqid;query;result]
  / local postback (reqid;query;result); an errorprefix string is a backend error
  if[(10h=type result) and errorprefix~(count errorprefix) sublist result;
    :sharderror[reqid;(count errorprefix) _ result]];
  if[not reqid in key .z.m.requests;:()];
  if[not null .z.m.requests[reqid;`returntime];:()];
  .z.m.shardresults[reqid],:enlist result;
  n:.z.m.requests[reqid;`remaining]-1;
  .z.m.requests:update remaining:n from .z.m.requests where requestid=reqid;
  if[0=n;checkresults reqid];
  };

sharderror:{[reqid;err]
  if[not reqid in key .z.m.requests;:()];
  if[not null .z.m.requests[reqid;`returntime];:()];
  .z.m.log[`error][`sharderror;"shard error for request ",string[reqid],": ",err];
  sendreply[reqid;errorprefix,err;0b];
  finishrequest[reqid;1b];
  };

addpc:{[t]
  / give a shard result the partition column first, derived from the time column, if it has none (the rdb):
  /  `date xcols update date:`date$time from t, or each row's partition as the tickerplant rolls
  e:(.z.m.eodtime`getpartition;.z.m.timecolumn);
  $[.z.m.partitioncolumn in cols t;t;.z.m.partitioncolumn xcols ![t;();0b;(enlist .z.m.partitioncolumn)!enlist e]]
  };

mergeshards:{[ts]
  / raze the shard results; a plain select across hdb and rdb gives differing columns: put the hdb shards first so
  / their column order wins, derive the partition column on the rest, and union-join by name
  if[1=count distinct cols each ts;:raze ts];
  :(uj/) addpc each ts iasc not .z.m.partitioncolumn in/: cols each ts;
  };

checkresults:{[reqid]
  / all shards in: map-reduce (`getdata) or apply joinfn (`execquery), then reply
  req:.z.m.requests reqid;
  res:$[req[`mode]~`execquery;
    .[{(0b;x y)};(req`joinfn;.z.m.shardresults reqid);{(1b;errorprefix,"join failed: ",x)}];
    .[{[by;aggd;t]
        (0b; $[0=count aggd; t;
               ?[t; (); $[0=count by;0b;(by)!by];
                 (key aggd)!{[o;spec] cs:(aggspecs spec 0)0; ((aggspecs spec 0)1) compname[o;]each cs[;0]}'[key aggd;value aggd]]])};
      / 0! - grouped shard results are keyed; unkey before razing
      (req`by;req`aggs;mergeshards 0!'.z.m.shardresults reqid); {(1b;errorprefix,"reduce failed: ",x)}]];
  / ordering and sublist apply once, to the merged result
  if[(req[`mode]~`getdata) and not res 0;
    res:@[{(0b;finish . x)};(req`ordering;req`rowlimit;res 1);{(1b;errorprefix,x)}]];
  if[res 0;.z.m.log[`error][`checkresults;"recombine failed for request ",string[reqid],": ",last res]];
  sendreply[reqid;last res;not res 0];
  finishrequest[reqid;res 0];
  };

finish:{[ordering;rowlimit;t]
  / order the merged result (first pair primary; a keyed result stays keyed), then take the sublist
  if[count ordering;
    if[count bad:ordering[;1] except cols 0!t;'"ordering column(s) not in result: ",fmt bad];
    t:keys[t] xkey {$[`asc=y 0;xasc;xdesc][y 1;x]}/[0!t;reverse ordering]];
  :$[null rowlimit;t;rowlimit sublist t];
  };

sendreply:{[reqid;result;status]
  req:.z.m.requests reqid;
  if[req`error;:()];
  tosend:$[()~req`postback;result;req[`postback],enlist result];
  $[req`sync; @[-30!;(req`clienth;not status;result);{}]; @[neg req`clienth;tosend;()]];
  };

finishrequest:{[reqid;err]
  .z.m.shardresults:(reqid,()) _ .z.m.shardresults;
  .z.m.requests:update error:err,returntime:.z.m.cp[] from .z.m.requests where requestid=reqid;
  };

submitshards:{[reqid;shards;timeout]
  / one local-mode (replyto 0Ni) asyncdispatch call per shard, replying to .dataaccess.shardresult
  {[reqid;timeout;stype;q]
    (.z.m.asyncdispatch`execqueryto)[0Ni; q; enlist stype; first; (.z.m.resultcallback;reqid); timeout; 0b]
    }[reqid;timeout]'[shards`servertype; shards`shardquery];
  };

/ --- request lifecycle helpers (shared by both entry points) ---

/ guard a deferred-sync request: sync must be permitted by config AND supported by this connection.
checksync:{[ctx;sync]
  if[not sync;:()];
  if[not .z.m.synccallsallowed;raiseerror[ctx;"synchronous calls are not allowed"]];
  if[not @[{-30!x;1b};(::);0b];raiseerror[ctx;"deferred response not supported on this connection"]];
  };

/ reply empty when nothing covers the range, honouring postback and sync
replyempty:{[clienth;postback;sync;empty]
  tosend:$[()~postback;empty;postback,enlist empty];
  $[sync;@[-30!;(clienth;0b;empty);{}];@[neg clienth;tosend;()]];
  .z.m.requestid:1+.z.m.requestid;
  };

normpostback:{[postback] $[11h=abs type postback;(),postback;postback]};

/ the one-row request table as an enlisted dict; recombine is (by;aggs;joinfn)
newrequest:{[clienth;reqid;nshards;mode;recombine;postback;timeout;sync]
  enlist `requestid`time`clienth`remaining`mode`by`aggs`joinfn`postback`timeout`returntime`error`sync!
    (reqid;.z.m.cp[];clienth;nshards;mode;recombine 0;recombine 1;recombine 2;postback;timeout;0Np;0b;sync)
  };

/ --- input checks for the dict getdata takes ---

fmt:{", " sv string (),x};
requiredkeys:`tablename`starttime`endtime;
validtypes:`tablename`starttime`endtime`grouping`aggregations`columns`filters`ordering`sublist!(-11h;-12 -14h;-12 -14h;-11 11h;0 11h;-11 11h;99h;0 11h;-5 -6 -7h);
allowedops:(=;~;<>;<;>;<=;>=;in;within;like);
notops:(in;within;like);
oneops:(=;~;<>;<;>;<=;>=);

/ a date start is the start of that day and a date end its last nanosecond
normtime:{[isend;t] $[-12h=type t;t;isend;-1+`timestamp$t+1;`timestamp$t]};

checktype:{[d;k]
  / one parameter has one of its valid types
  if[not (t:type d k) in validtypes k;'string[k]," input type incorrect - valid type(s):",(-1_.Q.s validtypes k)," - input type:",-1_.Q.s t];
  };

checkcond:{[cond]
  / one filter condition: (op;value) or (not;op;value)
  if[not (0h=type cond) and count[cond] in 2 3;'"Filters parameter values must be paired in the form (filter function;value(s)) or a list of three of the form (not;filter function;value(s))"];
  n:3=count cond;
  if[n and not (not)~first cond;'"Filters parameter values containing three elements must have the first element being the not keyword"];
  op:cond n;
  v:last cond;
  if[not op in allowedops;'"Allowed operators are: =, ~, <>, <, >, <=, >=, in, within, like. The last three may be preceeded with 'not' e.g. (not;within;80 100)"];
  if[n and not op in notops;'"The 'not' keyword may only preceed the operators within, in and like."];
  if[(op~(within)) and 2<>count v;'"(not)within statements within the filter parameter must contain exactly two values associated with it"];
  if[(op in oneops) and 1<>count v;'"The use of equalities and inequalities in the filter parameter warrants only one value"];
  };

checkfilters:{[f]
  / filter keys are columns; a single condition is enlisted, TorQ's rule: unless every item is a general list
  if[not 11h=type key f;'"Filters parameter key must be of type 11h"];
  v:{$[all 0h=type each x;x;enlist x]} each value f;
  checkcond each raze v;
  :(key f)!v;
  };

checkordering:{[o]
  / ordering is a (direction;column) pair or a list of them
  o:$[11h=type o;enlist o;o];
  if[not all 11h=type each o;'"Ordering parameter must contain pairs of symbols as its input"];
  if[not all 2=count each o;'"Ordering parameter's values must be paired in the form (direction;column)"];
  if[not all (first each o) in `asc`desc;'"The first item in each of the ordering parameter's pairs must be either `asc or `desc"];
  :o;
  };

checkaggs:{[a]
  / aggregation functions are supported and have the right number of input columns: wavg/vwap a (weight;value) pair, the rest one
  fns:a[;1];
  if[count bad:distinct fns where not fns in key aggspecs;
    '"unsupported agg fn(s): ",(", " sv string bad),"; supported: ",", " sv string key aggspecs];
  if[count bad:distinct fns where not (count each a[;2])=1+fns in `wavg`vwap;
    '"Incorrect number of input(s) entred for the following aggregations ",fmt bad];
  };

checkorderable:{[o;c;g;a]
  / with columns only those can be ordered; with aggregations the grouping and aggregation names; otherwise any column
  ok:$[0<count c;c;0<count a;g,a[;0];`$()];
  if[0=count ok;:()];
  if[0=count bad:distinct o[;1] except ok;:()];
  if[0<count c;'"Trying to order by column(s): ",fmt[bad]," that is not defined in the columns argument"];
  '"Ordering parameter contains column that is not defined by aggregations or grouping parameter";
  };

checkinputs:{[d]
  / validate a getdata request; returns it normalised (symbol lists, timestamps, unset options empty) or signals a message
  if[not 99h=type d;'"Input must be a dictionary"];
  if[not 11h=type key d;'"Input dictionary must have keys of type 11h"];
  k:key d;
  if[count m:requiredkeys except k;'"Required parameters missing:",fmt m];
  if[count m:k except key validtypes;'"Invalid parameter present:",fmt m];
  if[count m:where 1<count each group k;'fmt[m]," parameter(s) used more than once"];
  checktype[d] each k;
  st:normtime[0b;d`starttime];
  et:normtime[1b;d`endtime];
  if[st>et;'"Starttime parameter must be <= endtime parameter"];
  g:{x where not null x}(),getopt[d;`grouping;`];
  c:{x where not null x}(),getopt[d;`columns;`];
  a:getopt[d;`aggregations;()];
  a:$[11h=type a;enlist a;(0h=type a) and -11h=type first a;enlist a;a];
  a:a where 0<count each a;
  if[(0<count c) and 0<count a;'"Parameter:aggregations cannot be used in conjunction with parameter(s):columns"];
  if[count a;checkaggs a];
  f:getopt[d;`filters;()!()];
  f:$[0<count f;checkfilters f;()!()];
  o:getopt[d;`ordering;()];
  o:$[0<count o;checkordering o;()];
  if[count o;checkorderable[o;c;g;a]];
  :`tablename`starttime`endtime`grouping`aggregations`columns`filters`ordering`rowlimit!(d`tablename;st;et;g;a;c;f;o;`long$getopt[d;`sublist;0Nj]);
  };

replyerror:{[clienth;postback;sync;msg]
  / answer a rejected request: an async caller gets the error as a reply (postback honoured); a sync caller, whose
  / reply checksync has already deferred, gets it as a deferred error response
  .z.m.log[`error][`getdata;msg];
  if[sync;:@[-30!;(clienth;1b;errorprefix,msg);{}]];
  @[neg clienth;$[()~postback;errorprefix,msg;postback,enlist errorprefix,msg];()];
  };

/ --- public API ---

getdatato:{[clienth;dict;postback;timeout;sync]
  / getdatafull replying to clienth, not .z.w (the gateway's eod replay); a sync caller has already deferred
  / dict:     tablename, starttime, endtime; optional grouping, aggregations, columns, filters, ordering, sublist (see checkinputs).
  /           grouping: symbol list (`date normalised per backend). aggregations: an (out;fn;incol) triple or a list of them,
  /           e.g. ((`cnt;`count;`i);(`vol;`sum;`size)), fn in `count`sum`min`max`avg`wavg`vwap; none gives a plain row select.
  / postback: () for a plain reply, else (fn;args...) prepended to the result before sending.
  / timeout:  per-shard dispatch timeout (0Wn for none).
  / sync:     1b to answer the caller via a deferred (-30!) response; needs `synccallsallowed.
  if[not `log in key .z.m;'"di.dataaccess: init must be called before getdata"];
  postback:normpostback postback;
  if[sync and not .z.m.synccallsallowed;:replyerror[clienth;postback;sync;"synchronous calls are not allowed"]];
  r:@[{(1b;checkinputs x)};dict;{(0b;x)}];
  if[not first r;:replyerror[clienth;postback;sync;last r]];
  d:last r;
  by:d`grouping;
  aggs:d`aggregations;
  aggd:$[0=count aggs;()!();(aggs[;0])!flip(aggs[;1];aggs[;2])];  / outcol!(fn;incol)
  shards:getrouting[d`starttime;d`endtime];
  if[0=count shards; :replyempty[clienth;postback;sync;()]];            / nothing covers the range -> empty
  qs:buildshardquery[;d`tablename;by;aggd;;;.z.m.timecolumn;.z.m.partitioncolumn]'[shards`servertype;shards`rangestart;shards`rangeend];
  ts:datesrc[.z.m.timecolumn]'[shards`rangestart;shards`rangeend];
  qs:addoptions[;;.z.m.partitioncolumn;d`columns;d`filters;]'[shards`servertype;ts;qs];
  shards:shards,'flip(enlist`shardquery)!enlist qs;
  reqid:.z.m.requestid;
  / upsert as an enlisted dict
  .z.m.requests:.z.m.requests upsert newrequest[clienth;reqid;count shards;`getdata;(by;aggd;());postback;timeout;sync];
  .z.m.requests:update ordering:enlist d`ordering, rowlimit:d`rowlimit from .z.m.requests where requestid=reqid;
  .z.m.shardresults[reqid]:();
  submitshards[reqid;shards;timeout];
  .z.m.requestid:1+.z.m.requestid;
  };

/ getdatato for the caller; defers a sync reply
getdatafull:{[dict;postback;timeout;sync]
  checksync[`getdata;sync];
  :getdatato[.z.w;dict;postback;timeout;sync];
  };

/ getdatafull with no postback, no timeout, async; defined after getdatafull
getdata:{[dict]
  getdatafull[dict;();0Wn;0b]
  };

execquery:{[query;starttime;endtime;joinfn;postback;timeout;sync]
  / route a qSQL query string across the time partitions, filter each shard by time, scatter,
  / then recombine with the caller's joinfn
  if[not `log in key .z.m;'"di.dataaccess: init must be called before execquery"];
  checksync[`execquery;sync];
  postback:normpostback postback;
  shards:getrouting[starttime;endtime];
  if[0=count shards; :replyempty[.z.w;postback;sync;enlist[]]];
  qs:buildstringshardquery[query;;]'[shards`rangestart;shards`rangeend];
  shards:shards,'flip(enlist`shardquery)!enlist qs;
  reqid:.z.m.requestid;
  / by is an empty symbol vector so the general by column is not typed by the first row
  .z.m.requests:.z.m.requests upsert newrequest[.z.w;reqid;count shards;`execquery;(`$();()!();joinfn);postback;timeout;sync];
  .z.m.shardresults[reqid]:();
  submitshards[reqid;shards;timeout];
  .z.m.requestid:1+.z.m.requestid;
  };

/ error every open request with more than one shard, e.g. at an eod reload; late shards are then dropped
erroropen:{[msg]
  ids:exec requestid from .z.m.requests where null returntime, 1<remaining+count each .z.m.shardresults requestid;
  sendreply[;errorprefix,msg;0b] each ids;
  finishrequest[;1b] each ids;
  };

removerequests:{[age]
  .z.m.requests:delete from .z.m.requests where not null returntime, .z.m.cp[]>returntime+age;
  };

checkpartitions:{[t]
  if[not all `servertype`coverfrom`coverto in cols t;
    '"di.dataaccess: partitions table needs columns servertype, coverfrom, coverto"];
  };

/ replace the routing coverage table, e.g. at eod reload; ranges must not overlap
setpartitions:{[parts]
  checkpartitions parts;
  .z.m.partitions:parts;
  .z.m.log[`info][`setpartitions;"partition coverage refreshed: ",(", " sv string exec servertype from parts)];
  };

init:{[deps]
  if[99h<>type deps;'"di.dataaccess: deps must be a dict with `log and `timer keys"];
  if[not `log in key deps;'"di.dataaccess: log dependency is required"];
  if[99h<>type deps`log;'"di.dataaccess: log value must be a dict of `info`warn`error"];
  if[not all `info`warn`error in key deps`log;'"di.dataaccess: log dict needs `info`warn`error"];
  if[not `timer in key deps;'"di.dataaccess: timer dependency is required"];
  if[`partitions in key deps;checkpartitions deps`partitions];
  if[`eodtime in key deps;
    e:deps`eodtime;
    if[not $[99h=type e;all `getpartition`getpartitionstart in key e;0b];
      '"di.dataaccess: eodtime must be a dict with getpartition and getpartitionstart"]];
  .z.m.log:normlog deps`log;
  .z.m.timer:deps`timer;
  .z.m.asyncdispatch:asyncdispatch;
  .z.m.serverselect:serverselect;
  .z.m.cp:getopt[deps;`cp;{.z.p}];
  .z.m.synccallsallowed:getopt[deps;`synccallsallowed;0b];
  .z.m.requestkeeptime:getopt[deps;`requestkeeptime;0D00:30];
  .z.m.resultcallback:getopt[deps;`resultcallback;`.dataaccess.shardresult];
  .z.m.partitions:getopt[deps;`partitions;defaultpartitions];
  .z.m.timecolumn:getopt[deps;`timecolumn;`time];
  .z.m.partitioncolumn:getopt[deps;`partitioncolumn;`date];
  .z.m.eodtime:getopt[deps;`eodtime;calendar];
  .z.m.requests:requestschema;
  .z.m.shardresults:()!();
  .z.m.requestid:0;
  / publish the local-postback entry points at root so asyncdispatch's execqueryto can `value them
  set[`.dataaccess.shardresult;shardresult];
  set[`.dataaccess.sharderror;sharderror];
  .z.m.log[`info][`init;"di.dataaccess initialised"];
  (.z.m.timer`addjob)[`dataaccesspurge;removerequests;enlist .z.m.requestkeeptime;0D00:30;1h;()!()];
  };
