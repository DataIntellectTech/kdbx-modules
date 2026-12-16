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
  / every registered type, up or not: a down server's range still routes to it, so the request says it's inactive
  known:exec distinct servertype from (.z.m.serverselect`getserverstable)[];
  parts:select from .z.m.partitions where servertype in known;
  shards:select servertype,rangestart:coverfrom|starttime,rangeend:coverto&endtime from parts;
  select from shards where rangestart<rangeend
  };

/ the error for shards whose type has no server up, "" when all are up; it lists only the types getdata routes to
inactive:{[st]
  a:(exec distinct servertype from (.z.m.serverselect`getserverstable)[] where active) inter exec servertype from .z.m.partitions;
  $[count m:distinct st except a;
    "the following requested servers are currently inactive: ",(", " sv string m),". Available servers include: ",", " sv string a;
    ""]
  };

/ --- per-backend functional query building (the date-normalisation seam) ---

/ partitions as calendar days, the default for the roll
calendar:`getpartition`getpartitionstart!({`date$x};{`timestamp$x});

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

buildshardquery:{[servertype;tab;aggd;rs;re;tc;pc]
  / where: time within the shard range, after the date partition on the hdb, as TorQ's reorderwhere
  wc:enlist (within;tc;(rs;re));
  if[(servertype=`hdb) and not tc~pc; wc:(enlist (within;pc;partof each (rs;re))),wc];
  / no aggs -> plain row select (all cols); addoptions adds the by clause
  if[0=count aggd; :(?;tab;wc;0b;())];
  / expand each output col into its shard COMPONENT columns (compname!shardexpr), merge across cols
  a:(,/){[o;spec] cs:(aggspecs spec 0)0; (compname[o;]each cs[;0])!{[b;ic] b ic}[;spec 1]each cs[;1]}'[key aggd;value aggd];
  (?;tab;wc;0b;a)
  };

filtertree:{[ce;cond]
  / one filter condition, (op;value) or (not;op;value), as a where-clause entry on column expression ce;
  / symbol and list values are enlisted so the backend reads them as values, not column names or calls
  n:3=count cond;
  v:last cond;
  t:(cond n;ce;$[(11h=abs type v) or 0h=type v;enlist v;v]);
  :$[n;(not;t);t];
  };

/ a free-form tree with each atom pc swapped for e, the date derived on the rdb; an enlisted literal is a value, left alone
rdbdate:{[pc;e;t] $[pc~t;e;0h=type t;rdbdate[pc;e] each t;t]};

/ buckets a time column into n nanoseconds, as TorQ's xbarfunc; it runs on the backends, so it uses no module names
xbarfunc:{[n;x] t:type x; $[t=12h;n xbar x;t in 13 14h;n xbar 0D+`date$x;t within 15 19h;n xbar `timespan$x;'"timebar type error"]};

byentry:{[e;ff;req;k]
  / a by key's expression: freeformby's, else a grouping column, else the timebar bucket, as TorQ joins them in that order
  if[k in key req`freeformby;:ff req[`freeformby]k];
  if[k in req`grouping;:e k];
  :(xbarfunc;first req`timebar;e k);
  };

/ every condition on one filter column, as where-clause entries on its column expression ce
filterconds:{[ce;conds] filtertree[ce] each conds};

addoptions:{[servertype;ts;pc;req;tree]
  / add getdata's options to a buildshardquery tree, in TorQ's order (instrument column first, for the hdb's p#sym):
  /   select <columns>,<freeformcolumn> by <by> from tab where <partition>, <instrument column>, <time>, <rest>
  e:byexpr[servertype;ts;pc;];
  ff:rdbdate[pc;e pc];
  w:raze filterconds'[e each key req`filters;value req`filters];
  w,:ff each req`freeformwhere;
  m:(e req`instrumentcolumn)~/:{$[(not)~first x;x[1;1];x 1]} each w;
  n:-1+count tree 2;
  tree[2]:(n#tree 2),(w where m),(n _ tree 2),w where not m;
  if[count req`by;tree[3]:req[`by]!byentry[e;ff;req] each req`by];
  if[(()~tree 4) and 0<count[req`columns]+count req`freeformcolumn;tree[4]:(c!e each c:req`columns),ff each req`freeformcolumn];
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
validtypes:(`tablename`starttime`endtime`grouping`aggregations`columns`filters`ordering`sublist`instruments`instrumentcolumn`timebar,
  `freeformwhere`freeformby`freeformcolumn)!(-11h;-12 -14h;-12 -14h;-11 11h;0 11h;-11 11h;99h;0 11h;-5 -6 -7h;-11 11h;-11h;0h;10h;10h;10h);
allowedops:(=;~;<>;<;>;<=;>=;in;within;like);
notops:(in;within;like);
oneops:(=;~;<>;<;>;<=;>=);
timebarmap:`nanosecond`timespan`microsecond`second`minute`hour`day!1 1 1000 1000000000 60000000000 3600000000000 86400000000000;

/ the functions a free-form string may call: TorQ's operators and aggregations, arithmetic, casts and literal lists
freeformnames:`$" " vs "= ~ <> < > <= >= in within like not avg cor count cov dev distinct first last max med min prd sum var wavg wsum",
  " + - * % neg abs xbar $ enlist";
freeformfns:(=;~;<>;<;>;<=;>=;in;within;like;not;avg;cor;count;cov;dev;distinct;first;last;max;med;min;prd;sum;var;wavg;wsum;
  +;-;*;%;neg;abs;xbar;$;enlist);
/ parse leaves >=, <= and <> as compositions (not <, not >, not =)
compops:first each parse each ("a>=b";"a<=b";"a<>b");

normops:{[x]
  / a composition parse leaves for >=, <= or <> becomes the operator, so it's checked and sent as one
  $[99h=type x;key[x]!normops each value x;0h<>type x;x;any m:compops~\:x;(>=;<=;<>) first where m;normops each x]
  };

/ each free-form parameter's query around its string, and the path to its part of the parse tree
freeformquery:`freeformwhere`freeformby`freeformcolumn!(("select from t where ";"";2 0);("select by ";" from t";1#3);("select ";" from t";1#4));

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
  / a value is data: a function would be sent to the backend in the query
  if[100h<=type v;'"Filter values must be data, not functions"];
  if[not op in allowedops;'"Allowed operators are: =, ~, <>, <, >, <=, >=, in, within, like. The last three may be preceeded with 'not' e.g. (not;within;80 100)"];
  if[n and not op in notops;'"The 'not' keyword may only preceed the operators within, in and like."];
  if[(op~(within)) and 2<>count v;'"(not)within statements within the filter parameter must contain exactly two values associated with it"];
  if[(op in oneops) and 1<>count v;'"The use of equalities and inequalities in the filter parameter warrants only one value"];
  };

checknames:{[k;s]
  / a typed parameter names only columns: a dotted name is a global, or another table's column, on the backend
  s:(),s;
  if[count n:s where "." in/: string s;
    '"Parameter:",string[k]," reads ",string[first n],", which is not allowed. Only columns can be named"];
  };

tablecols:{[t]
  / the names a request on t may use; (::), unchecked, when its columns are unknown
  s:.z.m.schemas;
  if[0=count s;:(::)];
  if[not t in key s;'"Table:",(-3!t)," doesn't exist"];
  $[(::)~c:s t;(::);distinct c,`i,.z.m.partitioncolumn]
  };

checkcolumns:{[t;ok;k;s]
  / a name that isn't a column is read as a global on the backend
  if[(::)~ok;:()];
  if[count n:distinct ((),s) except ok;'"Column(s) ",(-3!n)," presented in ",(-3!k)," is not a valid column for ",-3!t];
  };

ffnames:{[x]
  / a free-form tree's names: its symbol atoms, not a dict's keys (output names) or symbol lists (literals)
  $[-11h=type x;enlist x;99h=type x;raze ffnames each value x;0h=type x;raze ffnames each x;`$()]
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
  / input columns are symbols: a general list in the tree would be called on the backend
  if[not all (type each a[;2]) in -11 11h;'"Aggregation input columns must be symbols"];
  };

checkorderable:{[o;c;b;a;fc]
  / with aggregations only the by keys and aggregation names can be ordered; with freeformcolumn its names, columns and
  / the by keys; with columns only those; otherwise any column
  ok:$[0<count a;b,a[;0];0<count fc;key[fc],c,b;0<count c;c;`$()];
  if[0=count ok;:()];
  if[0=count bad:distinct o[;1] except ok;:()];
  if[0=count a;'"Trying to order by column(s): ",fmt[bad]," that is not defined in the columns argument"];
  '"Ordering parameter contains column that is not defined by aggregations, grouping or timebar parameter";
  };

checktimebar:{[tb;a]
  / timebar is (size;unit;column) and needs aggregations; returns (bucket in nanoseconds;column)
  if[not (0h=type tb) and 3=count tb;'"Timebar parameter must be a list of length 3"];
  if[not type[tb 0] in -6 -7h;'"First argument of timebar must be either -6h or -7h"];
  if[-11h<>type tb 1;'"Second argument of timebar must be of type -11h"];
  if[-11h<>type tb 2;'"Third argument of timebar must be have type -11h"];
  if[0=count a;'"Aggregations parameter must be supplied in order to perform group by statements"];
  if[not tb[1] in key timebarmap;
    '"The input size of the timebar argument: ",string[tb 1],", is not an appropriate size. Appropriate sizes are: ",fmt key timebarmap];
  if[1>n:tb[0]*timebarmap tb 1;
    '"Timebar parameter's intervals are too small. Time-bucket intervals must be greater than (or equal to) one nanosecond"];
  :(n;tb 2);
  };

checkffwhere:{[s;conds]
  / each free-form where condition uses an allowed operator, and not only before in, within or like
  ops:first each conds;
  if[not all (first each conds[where (not)~/:ops;1]) in notops;'"Not operator must be used in conjucture with in, like or within oporators"];
  if[not all ops in allowedops,not;
    's," contains operators which can not be accepted. The following are allowed operators: =, <, >, <=, >=, in, within, like. ",
      "The last three may be preceeded with 'not' e.g. (not within;80 100)"];
  };

checkfns:{[k;t]
  / a free-form tree holds only allowed functions, wherever they sit, calls only through them, and names no global other
  / than .z.d and .z.p, in a symbol or a symbol list: a dotted name is not a column
  s:$[type[t] in -11 11h;(),t;`$()];
  if[count n:s where ("."=first each string s) and not s in `.z.d`.z.p;
    '"Parameter:",string[k]," reads ",string[first n],", which is not allowed. Only columns, .z.d and .z.p can be named"];
  if[(100h<=type t) and not any t~/:freeformfns;
    '"Parameter:",string[k]," uses ",(-3!t),", which is not allowed. Allowed: ",fmt freeformnames];
  if[0h<>type t;:()];
  if[-11h=type first t;
    '"Parameter:",string[k]," uses ",string[first t],", which is not allowed. Allowed: ",fmt freeformnames];
  checkfns[k] each t;
  / a call's head is a function, checked above: a symbol or expression there calls whatever it works out to
  if[(1<count t) and 100h>type f:first t;
    '"Parameter:",string[k]," uses ",(-3!f),", which is not allowed. Allowed: ",fmt freeformnames];
  };

parseff:{[k;s]
  / parse a free-form string into where conditions or a by or select dict, checked as TorQ does and for the functions it calls
  if[(k=`freeformby) and "!" in s;
    '"Freeformby parameter must not be entered as dictionary. Parameter should be entered in the following format: sym:sym, source:src"];
  p:freeformquery k;
  t:normops .[@[parse;p[0],s,p 1;{'"Parameter:",x," could not be parsed: ",y}string k];p 2];
  if[k=`freeformwhere;checkffwhere[s;t]];
  checkfns[k] each t;
  :t;
  };

checkinputs:{[d]
  / validate a getdata request; returns it normalised (symbol lists, timestamps, unset options empty) or signals a message
  if[not 99h=type d;'"Input must be a dictionary"];
  if[not 11h=type key d;'"Input dictionary must have keys of type 11h"];
  k:key d;
  if[count m:requiredkeys except k;'"Required parameters missing:",fmt m];
  if[count m:k except key validtypes;'"Invalid parameter present:",fmt m];
  if[count m:where 1<count each group k;'fmt[m]," parameter(s) used more than once"];
  / timebar's shape is checked by checktimebar, as TorQ
  checktype[d] each k except `timebar;
  ok:tablecols d`tablename;
  st:normtime[0b;d`starttime];
  et:normtime[1b;d`endtime];
  if[st>et;'"Starttime parameter must be <= endtime parameter"];
  g:{x where not null x}(),getopt[d;`grouping;`];
  c:{x where not null x}(),getopt[d;`columns;`];
  a:getopt[d;`aggregations;()];
  a:$[11h=type a;enlist a;(0h=type a) and -11h=type first a;enlist a;a];
  a:a where 0<count each a;
  p:`columns`freeformcolumn where (0<count c),`freeformcolumn in k;
  if[(0<count a) and 0<count p;'"Parameter:aggregations cannot be used in conjunction with parameter(s):",fmt p];
  if[count a;checkaggs a];
  tb:$[`timebar in k;checktimebar[d`timebar;a];()];
  f:getopt[d;`filters;()!()];
  f:$[0<count f;checkfilters f;()!()];
  ic:getopt[d;`instrumentcolumn;.z.m.instrumentcolumn];
  checknames'[`tablename`columns`grouping`aggregations`filters`timebar`instrumentcolumn;
    (d`tablename;c;g;raze a[;2];key f;$[count tb;tb 1;`$()];ic)];
  / ic defaults to sym, so it's checked only when the request uses it
  checkcolumns[d`tablename;ok]'[`columns`grouping`aggregations`filters`timebar`instrumentcolumn;
    (c;g;raze a[;2];key f;$[count tb;tb 1;`$()];$[any `instrumentcolumn`instruments in k;ic;`$()])];
  / instruments is a filter on the instrument column, ahead of any other filter on it
  if[`instruments in k;f[ic]:(enlist($[-11h=type d`instruments;=;in];d`instruments)),$[ic in key f;f ic;()]];
  fw:$[`freeformwhere in k;parseff[`freeformwhere;d`freeformwhere];()];
  fb:$[`freeformby in k;parseff[`freeformby;d`freeformby];(`$())!()];
  fc:$[`freeformcolumn in k;parseff[`freeformcolumn;d`freeformcolumn];(`$())!()];
  / a dotted name is a field of a column, e.g. time.minute: the column is checked
  checkcolumns[d`tablename;ok]'[`freeformwhere`freeformby`freeformcolumn;
    {`$first each "." vs' string x} each (ffnames each (fw;fb;fc)) except\:`.z.d`.z.p];
  / by keys in TorQ's order: timebar, grouping, freeformby, then the partition and instrument columns first
  b:$[0<count[a]+count[fc]+count fb;distinct (1_tb),g,key fb;`$()];
  h:(.z.m.partitioncolumn,ic) inter b;
  b:h,b except h;
  o:getopt[d;`ordering;()];
  o:$[0<count o;checkordering o;()];
  if[count o;checkorderable[o;c;b;a;fc]];
  :(`tablename`starttime`endtime`grouping`aggregations`columns`filters`ordering`rowlimit`timebar,
    `freeformwhere`freeformby`freeformcolumn`by`instrumentcolumn)!
    (d`tablename;st;et;g;a;c;f;o;`long$getopt[d;`sublist;0Nj];tb;fw;fb;fc;b;ic);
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
  / dict:     tablename, starttime, endtime; optional grouping, aggregations, columns, filters, ordering, sublist, instruments,
  /           instrumentcolumn, timebar, freeformwhere, freeformby, freeformcolumn (see checkinputs).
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
  by:d`by;
  aggs:d`aggregations;
  aggd:$[0=count aggs;()!();(aggs[;0])!flip(aggs[;1];aggs[;2])];  / outcol!(fn;incol)
  shards:getrouting[d`starttime;d`endtime];
  if[0=count shards; :replyempty[clienth;postback;sync;()]];            / nothing covers the range -> empty
  if[count e:inactive shards`servertype;:replyerror[clienth;postback;sync;e]];
  qs:buildshardquery[;d`tablename;aggd;;;.z.m.timecolumn;.z.m.partitioncolumn]'[shards`servertype;shards`rangestart;shards`rangeend];
  ts:datesrc[.z.m.timecolumn]'[shards`rangestart;shards`rangeend];
  qs:addoptions[;;.z.m.partitioncolumn;d;]'[shards`servertype;ts;qs];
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
  if[count e:inactive shards`servertype;:replyerror[.z.w;postback;sync;e]];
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

checkschemas:{[s]
  if[not $[(()!())~s;1b;(99h=type s) and 11h=type key s;all {((::)~x) or 11h=type x} each value s;0b];
    '"di.dataaccess: schemas must be a dict of table -> column symbols or (::)"];
  };

/ replace the table!columns getdata checks names against, (::) when unknown
setschemas:{[s]
  checkschemas s;
  .z.m.schemas:s;
  .z.m.log[`info][`setschemas;"table schemas refreshed: ",$[count s;fmt key s;"none"]];
  };

init:{[deps]
  if[99h<>type deps;'"di.dataaccess: deps must be a dict with `log and `timer keys"];
  if[not `log in key deps;'"di.dataaccess: log dependency is required"];
  if[99h<>type deps`log;'"di.dataaccess: log value must be a dict of `info`warn`error"];
  if[not all `info`warn`error in key deps`log;'"di.dataaccess: log dict needs `info`warn`error"];
  if[not `timer in key deps;'"di.dataaccess: timer dependency is required"];
  if[`partitions in key deps;checkpartitions deps`partitions];
  if[`schemas in key deps;checkschemas deps`schemas];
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
  .z.m.schemas:getopt[deps;`schemas;()!()];
  .z.m.timecolumn:getopt[deps;`timecolumn;`time];
  .z.m.partitioncolumn:getopt[deps;`partitioncolumn;`date];
  .z.m.instrumentcolumn:getopt[deps;`instrumentcolumn;`sym];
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
