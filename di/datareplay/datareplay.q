/ datareplay implementation: build tickerplant-style upd messages and timer calls from historical data
/ converted from TorQ code/common/datareplay.q

/ default values for optional params keys
defaults:`timer`h`syms`replayinterval`timerinterval`tc`timerfunc`where!(0b;0;`symbol$();`timespan$0n;`timespan$0n;`time;`.z.ts;());

/ interval between timer messages when params[`timerinterval] is not set
defaulttimerinterval:0D00:00:10;

/ log an error through the injected logger, then signal it to the caller
raiseerror:{[ctx;msg] .z.m.logerr[ctx;msg]; '"di.datareplay: ",string[ctx],": ",msg};

/ build an upd message for table tn
updmsg:{[tn;data] (`upd;tn;data)};

/ times s, s+p, s+2p ... towards e, counted by p-aligned blocks (as in TorQ); the last time can fall
/ after e, or stop short of e when s is not a multiple of p or p is longer than e-s
getbuckets:{[s;e;p] s+p*til ceiling[1+e%p]-ceiling s%p};

tableselectstatement:{[params]
  / functional select for one table, run on params[`h]
  / select from tn where date within `date$(sts;ets), sym in syms, <where>, tc within (sts;ets)
  / sym and custom where clauses are omitted when empty
  datec:enlist(within;`date;(enlist;`date$params`sts;`date$params`ets));
  symc:$[count params`syms;enlist(in;`sym;enlist params`syms);()];
  timec:enlist(within;params`tc;(enlist;params`sts;params`ets));
  :(?;params`tn;enlist datec,symc,params[`where],timec;0b;());
  };

streambytime:{[params]
  / one message per distinct timestamp in the table
  times:params[`t]params`tc;
  :([]time:distinct times;msg:updmsg[params`tn] each (where differ times) cut params`t);
  };

streambyinterval:{[params]
  / one message per replayinterval bucket, timed at the first row in the bucket
  buckets:getbuckets[params`sts;params`ets;params`replayinterval];
  / with sts prepended, bin gives the index of the first row after each bucket boundary
  cuts:distinct (params[`sts],params[`t]params`tc) bin buckets;
  cuts:0,cuts where cuts>0;
  msgs:cuts cut params`t;
  / drop empty chunks; TorQ dropped the last chunk instead, losing rows when the buckets stop short of ets
  msgs:msgs where 0<count each msgs;
  :([]time:{first x y}[;params`tc] each msgs;msg:updmsg[params`tn] each msgs);
  };

/ data stream builders keyed on whether replayinterval is null
streamby:01b!(streambyinterval;streambytime);

tabledatatodatastream:{[params]
  / convert table data params[`t] for table params[`tn] to ([] time; msg)
  / bucketed by params[`replayinterval] if set, otherwise one message per distinct timestamp
  params[`t]:params[`tc] xasc delete date from params`t;
  :streamby[null params`replayinterval] params;
  };

queryfailed:{[params;e]
  / log and signal a failed table query
  raiseerror[`tabletodatastream;"query failed for table ",string[params`tn]," on handle ",string[params`h],": ",e];
  };

tabletodatastream:{[params]
  / query table params[`tn] on params[`h] and convert the result to a data stream
  t:@[params`h;(eval;tableselectstatement params);queryfailed params];
  .z.m.loginfo[`tabletodatastream;"retrieved ",string[count t]," rows from ",string params`tn];
  :tabledatatodatastream params,enlist[`t]!enlist t;
  };

gettimers:{[params]
  / timer messages (timerfunc;time) every params[`timerinterval] from sts towards ets
  times:getbuckets[params`sts;params`ets;params`timerinterval];
  :([]time:times;msg:params[`timerfunc],'times);
  };

tablestodatastream:{[params]
  / build ([] time; msg) sorted by time from historical tables
  / params[`tabs] is list of tables to get - Required
  / params[`sts] is start of time window to get - Required
  / params[`ets] is end of time window to get - Required
  / params[`syms] is list of instruments to get - Default all syms
  / params[`where] is a list of additional where clauses in functional form - Default none
  / params[`timer] is whether or not to generate timer messages - Default 0b
  / params[`h] is handle to hdb - Default 0 (self)
  / params[`replayinterval] is the interval to bucket the data messages into - Default none, one message per timestamp
  / params[`timerinterval] is the interval between timer messages - Default 10 seconds, only used if timer is true
  / params[`tc] is the time column of the tables specified - Default `time
  / params[`timerfunc] is the timer function to use in timer messages - Default `.z.ts
  if[not initialised;'"di.datareplay: call init first - see di.util.log for a default logger"];
  params:defaults,params;
  if[count missing:`tabs`sts`ets except key params;raiseerror[`tablestodatastream;"missing parameters: "," " sv string missing]];
  params[`tabs]:(),params`tabs;
  params[`timerinterval]:defaulttimerinterval^params`timerinterval;
  .z.m.loginfo[`tablestodatastream;"building data stream for ",(", " sv string params`tabs)," from ",string[params`sts]," to ",string params`ets];
  ds:raze {tabletodatastream x,enlist[`tn]!enlist y}[params] each params`tabs;
  if[params`timer;ds,:gettimers params];
  ds:`time xasc ds;
  .z.m.loginfo[`tablestodatastream;"built ",string[count ds]," messages"];
  :ds;
  };
