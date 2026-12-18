/ check the primer an LLM agent is given (qsp.api.primer`q): every q example in it runs through qsp.
/ The primer is written on a made-up schema, so that it names nothing in a real database: this
/ builds that schema as a small partitioned HDB - execs, bbo, parents and book by date, refdata
/ unpartitioned - loads it under a policy that reads all of it with requirepartition on, and runs
/ each example as that policy's user. Exits 1 if any example is refused or fails
/   q di/qsp/examples/primer/check.q -db DIR
/ each example is one line between ```q and ``` (indented in a list or not)

here:{[f] d:$[count i:where f="/";(1+last i)#f;"./"]; :$["/"=first d;d;system["cd"],"/",d];} string .z.f;
if[not @[{get x;1b};`.Q.m.SP;0b];-2"qsp needs KDB-X, and this is kdb+ ",string .z.K;exit 1];
.Q.m.SP:(enlist here,"../../../../"),.Q.m.SP;
qsp:use`di.qsp;

o:.Q.opt .z.x;
if[not `db in key o;-2"usage: q check.q -db DIR";exit 2];
db:first o`db;
if["/"<>first db;db:system["cd"],"/",db];
system"rm -rf ",db;

/ ------------------------------------------------------------------ the made-up schema, as an HDB
days:2026.10.01+til 7;
syms:`ABC`XYZ;
ts:{[d;n] :asc d+09:30+`timespan$n?06:30:00.000000000;};
/ n rows of table f for each sym on day d, sym first and parted, time sorted within it
gen:{[f;n;d] :`sym xasc raze f[d;;n] each syms;};
lvl:{[n] :100*1+n?9i;};
mk:([
  execs:{[d;s;n] :([]sym:n#s;time:ts[d;n];venue:n?`N`O;px:100+0.01*n?500;qty:100*1+n?20i;dir:n?`buy`sell;acct:n?`A1`A2;oid:`$"o",/:string n?50);};
  bbo:{[d;s;n] b:100+0.01*n?500; :([]sym:n#s;time:ts[d;n];venue:n?`N`O;bpx:b;apx:b+0.01*1+n?5;bqty:lvl n;aqty:lvl n);};
  parents:{[d;s;n] :([]sym:n#s;time:ts[d;n];oid:`$"o",/:string til n;dir:n?`buy`sell);};
  book:{[d;s;n] b:100+0.01*n?500; :([]sym:n#s;time:ts[d;n];b1:b;b2:b-0.01;b3:b-0.02;b4:b-0.03;b5:b-0.04;bq1:lvl n;bq2:lvl n;bq3:lvl n;bq4:lvl n;bq5:lvl n;
    a1:b+0.01;a2:b+0.02;a3:b+0.03;a4:b+0.04;a5:b+0.05;aq1:lvl n;aq2:lvl n;aq3:lvl n;aq4:lvl n;aq5:lvl n);}]);
rows:`execs`bbo`parents`book!60 120 50 40;
{[d] {[d;t] .[t;();:;gen[mk t;rows t;d]]; .Q.dpft[hsym`$db;d;`sym;t];}[d] each key mk;} each days;
(hsym`$db,"/refdata/") set .Q.en[hsym`$db] ([]sym:syms;nm:("Abc Corp";"Xyz Plc");grp:`Tech`Energy);
system"l ",db;

/ ------------------------------------------------------------------ a policy that reads it all
p:{[p;t] p:qsp.table[p;t;::]; :qsp.grant[p;`reader;t;qsp.ALL;()];}/[qsp.policy[];`execs`bbo`parents`book`refdata];
p:qsp.member[p;`pr;`reader];
p:qsp.configure[p;([requirepartition:1b])];

/ ------------------------------------------------------------------ every example
pl:trim "\n" vs qsp.api.primer`q;
pi:where pl like "```q";
failed:();
if[not all pl[pi+2] like "```";-1"  ** a primer example spans more than one line";failed,:enlist"primer layout"];
{[q] e:@[{qsp.run[p;`pr;x];""};q;{x}];
  if[count e;-1"  ** primer: ",q," was refused: ",e;failed,:enlist q]} each pl pi+1;
-1 string[count pi]," primer examples run on the made-up schema, partitioned, with requirepartition on";
-1 $[count failed;string[count failed]," did not run";"every example ran"];
exit `long$0<count failed;
