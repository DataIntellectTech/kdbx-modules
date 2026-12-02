/ serve a qsp policy on a port: the one process every client of qsp - agenticq, a gateway, a q
/ user - points at, whatever holds the data
/   q di/qsp/bin/serve.q -p 5100 -U users.txt -db DIR -policy DIR          the data in this process
/   q di/qsp/bin/serve.q -p 5100 -U users.txt -example [-large]             qsp's equities example
/   q di/qsp/bin/serve.q -p 5100 -U users.txt -gw HOST:PORT -policy DIR     the data in another process
/ An estate whose tables are spread over several processes is served by a compiler with
/ executors: examples/ticker/compiler.q, and docs/estate.md
/ options
/   -p N              the port (default 5100)
/   -U FILE           q's logins, user:password lines (password plain or md5). Required: qsp checks
/                     names, -U checks passwords
/   -db DIR           a database to load, with -policy DIR (its defs.q is loaded before the policy)
/   -example          the equities example, built in $TMPDIR/qsp-example-db if need be; -large its
/                     large database and the surveillance policy
/   -gw HOST:PORT     evaluate each policed query there: a process that holds the data and loads the
/                     policy's defs.q - your gateway, or examples/gateway/data.q. Nothing is loaded
/                     here but the policy. -gwlogin L -gwpass P log in to it
/   -cache DIR        with -gw: keep results by the md5 of the rewrite (di.qsp.cache), in memory and
/                     in DIR ("" for memory only); -watch SECS evaluates again those whose
/                     dependencies changed, every SECS (needs di.state)
/   -gateway L ...    logins that may name users - agenticq's - added to the policy's gateways
/   -export GROUP     the group (or user) that may save results out of the database
/   -config K=V ...   any other setting, as qsp.configure takes it (receiptcells=1)
/   -load FILE ...    q to load before the policy: functions its terms or users' queries call
/   -T SECS -w MB     q's own: with the data here, queries run here. -T defaults to 30
/ A password is named, never given: "env:VAR" reads it from the environment

here:{[f] d:$[count i:where f="/";(1+last i)#f;"./"]; :$["/"=first d;d;system["cd"],"/",d];} string .z.f;
if[not @[{get x;1b};`.Q.m.SP;0b];-2"qsp needs KDB-X";exit 1];
.Q.m.SP:(enlist here,"../../../"),.Q.m.SP;
qsp:use`di.qsp;

o:.Q.opt .z.x;
/ -large is the example's large database
if[`large in key o;o[`example]:enlist ""];
opt:{[k;d] :$[k in key o;" " sv o k;d];};
full:{[p] :$["/"=first p;p;system["cd"],"/",p];};
secret:{[pw] :$[pw like "env:*";getenv`$4_pw;pw];};
die:{[m] -2"qsp: ",m; exit 2};
tmp:$[count t:getenv`TMPDIR;t;"/tmp"];
eq:.Q.m.mp[`di.qsp],"/examples/equities/";

if[not any .z.X in ("-u";"-U");die"nothing would check a login's password - start q with -U FILE (user:password lines)"];
if[1<sum `db`example`gw in key o;die"give one of -db, -example and -gw"];
if[not any `db`example`gw in key o;die"give -db DIR -policy DIR, -example, or -gw HOST:PORT -policy DIR"];

/ ------------------------------------------------------------------ the policy, and where its data is
pdir:full $[`policy in key o;opt[`policy;""];`large in key o;eq,"policylargeequitiesdb";`example in key o;eq,"policy";die"-policy DIR is required"];
local:not `gw in key o;
if[local;
  db:full $[`db in key o;opt[`db;""];`large in key o;eq,"largeequitiesdb";tmp,"/qsp-example-db"];
  if[()~key hsym`$db;
    if[not `example in key o;die"no database at ",db];
    if[`large in key o;die"no large example database at ",db];
    system"l ",eq,"mkhdb.q";
    -1"building the example database in ",db;
    mkhdb[db;5]];
  system"l ",db];
{system"l ",full x} each $[`load in key o;o`load;()];
/ fromfiles loads the policy's defs.q first: the functions its row filters call
p:qsp.fromfiles pdir;
if[`gateway in key o;p:qsp.gateway[p;`$o`gateway]];
if[`export in key o;p:qsp.configure[p;enlist[`exportgroup]!enlist `$opt[`export;""]]];
if[`config in key o;
  kv:{"=" vs x} each o`config;
  if[not all 2=count each kv;die"-config takes KEY=VALUE, e.g. -config receiptcells=1"];
  ks:`$kv[;0];
  if[count bad:ks except key p`config;die"unknown setting: ",", " sv string bad];
  / each value as the type the setting has
  vals:{[c;k;v] t:type c k; $[t=-11h;`$v;t=-1h;any v~/:("1";"1b";"true");t<0;(upper .Q.t abs t)$v;v]}[p`config]'[ks;kv[;1]];
  p:qsp.configure[p;ks!vals]];

/ ------------------------------------------------------------------ evaluating somewhere else
if[not local;
  a:":" vs opt[`gw;""];
  gwa:`$":",a[0],":",a[1],":",opt[`gwlogin;""],":",secret opt[`gwpass;""];
  gw:@[hopen;(gwa;5000);{die"cannot reach the data process at ",opt[`gw;""]," (",x,")"}];
  / its partitions and partitioned tables: without them the partition checks pass everything and
  / nothing is cached. Taken again on the timer
  refresh:{[] .Q.pv:gw".Q.pv"; .Q.pt:gw".Q.pt";};
  refresh[];
  ev:{[x] gw x};
  if[`cache in key o;
    ca:use`di.qsp.cache;
    if[count d:opt[`cache;""];ca.setup enlist[`dir]!enlist full d];
    ev:ca.wrap ev];
  .z.pg:.z.ps:ev;
  tick:{[x] refresh[]; if[`cache in key o;if[`watch in key o;ca.check[]]];};
  if[`watch in key o;if[`cache in key o;ca.watch[]]];
  .z.ts:tick;
  system"t ",string 1000*$[`watch in key o;"J"$opt[`watch;"60"];60]];

/ with the data here a query runs here: -T stops what q interprets, not one long primitive, and only
/ -w caps the memory one takes
if[local;
  if[0=system"T";system"T 30"];
  if[0=.Q.w[]`wmax;-2"qsp: WARNING no memory cap - a query that reads too much takes the machine's memory. Start q with -w MB"]];

qsp.auditto`auditlog;
if[0=system"p";system"p ",opt[`p;"5100"]];
qsp.serve p;

-1"";
-1"  qsp ",qsp.version,"     port ",string system"p";
-1"  policy       ",pdir;
-1"  data         ",$[local;db," (",(string count .Q.pv)," partitions)";"evaluated at ",opt[`gw;""],$[`cache in key o;", with the cache";""]];
-1"  users        ",", " sv string exec distinct user from qsp.access[p;`];
-1"  gateways     ",$[count p`gateways;", " sv string p`gateways;"none - agenticq logs in as one: -gateway LOGIN"];
-1"  export       ",$[null p[`config;`exportgroup];"nobody";string p[`config;`exportgroup]];
-1"";
