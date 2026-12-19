/ the data process for examples/gateway: it stands in for your gateway, and has no qsp. See
/ docs/gateway.md
/   q di/qsp/examples/gateway/data.q -p 5200 [-large | -db DIR -policy DIR]
/ It loads qsp's equities HDB (built by q di/qsp/examples/equities/hdb.q, in $TMPDIR/qsp-example-db
/ by default) and the q its policy names, defs.q: the row filters in a rewritten query call those
/ functions by name, and they read its tables (coverage, deskheads). -large loads the large
/ equities HDB and its policy's defs.q instead, as bin/serve.q -large does.
/ It counts what it evaluates for qsp, for bench.q: .gw.n queries, .gw.ms milliseconds
/ Like the gateway it stands in for, it evaluates whatever it is sent, unpoliced: qsp is the
/ enforcement point. Only the qsp process may reach it - start it with -U and a users file holding
/ qsp's login alone, or keep its port where only qsp can connect (docs/gateway.md)

here:{[f] d:$[count i:where f="/";(1+last i)#f;"./"]; if["/"<>first d;d:system["cd"],"/",d]; :d;} string .z.f;

o:.Q.opt .z.x;
eq:here,"../equities/";
large:`large in key o;
db:$[`db in key o;first o`db;large;eq,"largeequitiesdb";$[count t:getenv`TMPDIR;t;"/tmp"],"/qsp-example-db"];
pd:$[`policy in key o;first o`policy;large;eq,"policylargeequitiesdb";eq,"policy"];
if[()~key hsym`$db;-2"no database at ",db,": build it with q di/qsp/examples/equities/hdb.q, or di/qsp/bin/serve.q -example";exit 1];
system"l ",db;
if[not ()~key hsym`$pd,"/defs.q";system"l ",pd,"/defs.q"];
-1"data process: ",db," and ",pd,"/defs.q on ",string system"p";

/ (eval;tree) is what qsp sends: count it, and the time it takes
.gw.n:0; .gw.ms:0f;
.z.pg:{[x]
  if[not $[0h=type x;$[2=count x;(eval)~first x;0b];0b];:value x];
  t:.z.p; .gw.n+:1; r:value x; .gw.ms+:(.z.p-t)%1e6; r};
