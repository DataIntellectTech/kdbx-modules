/ replay queries through a qsp process, in their order and as their users, and time them: what the
/ cache is worth on real traffic. See docs/gateway.md
/   q di/qsp/examples/gateway/bench.q -queries FILE [-qsp localhost:5100] [-login gateway]
/                                     [-data localhost:5200] [-users u1,u2] [-passes 1] [-out FILE.csv]
/ FILE is a CSV with user and text columns, or a copy of an agenticq journal (agenticq.log), whose
/ queries that ran are replayed. Copy a journal out of its store first: opening a store rewrites it.
/ Only users the qsp process's policy knows (or -users) are replayed. With -data, the data process's
/ own count of what it evaluated (data.q's .gw.n and .gw.ms) is read before and after, so the work
/ the cache saved is measured where it happens. A query whose text was replayed before, as the same
/ user, is a repeat; one the cache answers need not be, since queries written differently can
/ rewrite to the same tree. Run it against bin/serve.q -gw without -cache, then with it, and compare

o:.Q.opt .z.x;
opt:{[k;d] :$[k in key o;first o k;d];};
if[not `queries in key o;-2"bench.q needs -queries FILE: a CSV of user,text, or a copy of an agenticq journal (agenticq.log)";exit 1];
h:hopen `$":",opt[`qsp;"localhost:5100"],":",opt[`login;"gateway"],":x";
d:$[`data in key o;hopen `$":",o[`data;0];0Ni];
passes:"J"$opt[`passes;"1"];

/ the queries: a CSV with user and text columns, or an agenticq journal - a q log of (table;row),
/ of which the queries that ran (status ok) are taken
qf:opt[`queries;""];
qs:$[qf like "*.csv";
  [t:("S*";enlist ",")0:hsym`$qf; update time:.z.p from select user,text from t];
  [es:get hsym`$qf; es:es where {$[2=count x;`queries~first x;0b]} each es;
    t:es[;1]; select time,user,text from t where status=`ok]];
us:$[`users in key o;`$"," vs o[`users;0];(h(`.qsp.api;`users))`users];
qs:select from qs where user in us;
if[0=count qs;-2"no queries to replay for ",", " sv string us;exit 1];
-1"replaying ",string[count qs]," queries for ",(", " sv string distinct qs`user),", ",string[passes]," pass(es)";

/ the data process's counters: (queries;ms), or nulls without -data
work:{[] :$[null d;0N 0n;d"(.gw.n;.gw.ms)"];};

one:{[q;u]
  t:.z.p;
  r:@[h;(`.qsp.execasr;q;u);{`status`reason!(`error;x)}];
  :`ms`status`rows!((.z.p-t)%1e6;r`status;$[`ok=r`status;count r`result;0N]);
  };

pass:{[n]
  w0:work[];
  r:qs,'one'[qs`text;qs`user];
  w1:work[];
  / not i: in a select, i is the row's index
  r:update pass:n,repeat:(n>1)|{(til count x)>x?x} flip (user;text) from r;
  :(r;w1-w0);
  };

res:pass each 1+til passes;
rs:raze res[;0];

pct:{[p;x] :$[count x;(asc x) floor p*count x;0n];};
summ:{[r] :`queries`ms_total`ms_median`ms_p90`ms_max!(count r;sum r`ms;med r`ms;pct[0.9;r`ms];max r`ms);};
-1"";
show ([]pass:1+til passes) ,' ({summ x} each res[;0]) ,' ([]data_queries:res[;1;0];data_ms:res[;1;1]);
-1"";
-1"by first time and repeat, over every pass:";
show 0!select queries:count i,ms_total:sum ms,ms_median:med ms,ms_p90:pct[0.9;ms] by repeat from rs;
if[count e:select from rs where status<>`ok;-1"";-1"not ok on replay: ",string count e;show 5 sublist select user,status,text from e];
if[`out in key o;(hsym`$o[`out;0]) 0: csv 0: select pass,time,user,repeat,status,rows,ms,text from rs;-1"";-1"each query: ",o[`out;0]];
exit 0
