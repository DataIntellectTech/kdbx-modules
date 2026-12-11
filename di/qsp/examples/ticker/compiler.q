/ compiler.q - the ticker estate's compile service: qsp, the policy and the catalogue, and no data
/   q di/qsp/examples/ticker/compiler.q -p 5020 -keys DIR -exec gw=HOST:PORT -U users.txt
/ -keys  the plan keys: DIR/<via>/<kid>.key for each executor class the catalogue names - gw here.
/        A class with no key gets one, for the example; in production each is made once, kept as a
/        secret, and given to that class's executors alone (exec.q -plankeys DIR/gw)
/ -exec gw=HOST:PORT  the gateway that runs the plans of executor class gw (exec.q), and through
/        which what each source holds - the HDB's partitions, each RDB's day - is read, as plans
/        this process seals, so plans and brief follow the data. -execlogin L (default qsp) is the
/        login this process gives it, one of exec.q's -agents; -execpass P its password (env:VAR)
/ -audit FILE  every decision qsp records - planned, allowed, denied, error - appended to FILE as a
/        line of JSON as it is made: the audit log qsp keeps in memory is trimmed to auditmax
/ A client - agenticq - sends it (`.qsp.execasr;query;user;ctx) as a gateway login, as it would a
/ qsp that holds the data. It compiles the query into a plan sealed for the gateway, has the
/ gateway run it (exec.q), and finalizes the attested result for the receipt: the answer is
/ execasr's either way. It never connects to the data: every check that needs none - the rewrite, the row filters and
/ their lookups, columns, functions, partition and rate limits - runs here, and the result bounds
/ travel in the plan, to be enforced where the data is

here:{[f] d:$[count i:where f="/";(1+last i)#f;"./"]; if["/"<>first d;d:system["cd"],"/",d]; :d;} string .z.f;
.Q.m.SP:(enlist here,"../../../../"),.Q.m.SP;
qsp:use`di.qsp;

o:.Q.opt .z.x;
if[not `keys in key o;-2"give -keys DIR: the plan keys, DIR/<via>/<kid>.key";exit 1];
kd:first o`keys;

/ the policy, its defs.q with it
p:qsp.fromfiles here,"policy";
c:qsp.catalogue here,"catalogue.csv";

/ a key for each executor class that has none
{[kd;v] d:kd,"/",string v; if[()~key hsym`$d;system"mkdir -p ",d;system"chmod 700 ",d];
  if[0=count {x where x like "*.key"} key hsym`$d;-1"new plan key for ",string[v],": ",string qsp.newplankey `$d];
  }[kd] each distinct c`via;

qsp.planner[here,"catalogue.csv";kd];

/ the audit log, durably: a JSON line per decision. The rewritten tree goes as q text
if[`audit in key o;
  af:hopen hsym`$first o`audit;
  qsp.auditsink {[af;r] neg[af] .j.j @[r;`rewritten;{$[10h=type x;x;-3!x]}];}[af]];

/ what each source holds and reports about itself - its dates, memory, timeout and table rows -
/ asked through the gateway as async plans this process seals. The answer comes back as a message,
/ so the compiler never waits on a process, and a busy one only answers later. Estimates are made
/ from these reports and ask nobody anything. Each source is asked:
/   every 2 seconds until it first answers, with everything (full) - once an answer is due, it
/     waits for it, up to a minute
/   every 30 seconds after, for its memory, timeout and dates - cheap everywhere - and the rows of
/     its tables that are not partitioned, which q counts at once
/   fully again when an HDB gains a date (its partitions' rows, counted once each by .Q.cn and kept
/     there), and every 10 minutes on any other process (rows, and distinct symbols, which drift)
gwaddr:$[`exec in key o;`$":",last "=" vs first o`exec;`];
gwh:0Ni;
light:0D00:00:30;
fullevery:0D00:10;
giveup:0D00:01;
/ each source: what kind of rows it holds, its executor, and where asking it stands
kinds:exec rows by source from c;
srcs:key kinds;
kind:srcs!{$[`history in x;`history;`today in x;`today;`all]} each value kinds;
via:srcs!{[c;s] first exec via from c where source=s}[c] each srcs;
pending:srcs!(count srcs)#0N;
sent:answered:full:srcs!(count srcs)#0Np;
needfull:srcs!(count srcs)#1b;
dates:srcs!(count srcs)#enlist 0#.z.d;
cid:0;
ask:{[s;f]
  cid::cid+1;
  r:@[neg gwh;(`planasync;cid;qsp.sealparts[via s;enlist (s;(qsp.statsfn;f))]);{[s;e] -2"compiler: ",string[s]," not asked: ",e;0b}[s]];
  if[0b~r;:()];
  pending[s]:cid;
  sent[s]:.z.p;
  };
/ a source's answer, (`.exec.done;cid;ok;report): the report as the gateway attests it, value hash sig
answer:{[i;ok;v]
  s:pending?i;
  if[not s in srcs;:()];
  pending[s]:0N;
  if[not ok;-2"compiler: ",string[s]," did not answer: ",$[10h=type v;v;-3!v];:()];
  if[99h=type v;if[`value`hash`sig~key v;v:v`value]];
  if[(kind[s] in `today`history)and (type v`dates) in -14 14h;
    v[`dates]:(),v`dates;
    / an HDB with a new date: its partitions' rows next time
    if[(`history=kind s)and not (v`dates)~dates s;needfull[s]:1b];
    dates[s]:v`dates;
    qsp.held[s;v`dates]];
  qsp.stats[s;v];
  answered[s]:.z.p;
  if[`card in key v;full[s]:.z.p;needfull[s]:0b];
  };
tick:{[]
  if[null gwaddr;:()];
  if[null gwh;gwh::@[hopen;(gwaddr;1000);{0Ni}]];
  if[null gwh;:()];
  n:.z.p;
  {[n;s]
    / an answer that never came - the gateway times out at 30 seconds, and says so
    if[not null pending s;$[n>giveup+sent s;pending[s]:0N;:()]];
    if[null answered s;:ask[s;1b]];
    if[(needfull s)or(not `history=kind s)and n>fullevery+full s;:ask[s;1b]];
    if[n>light+answered s;:ask[s;0b]];
    }[n] each srcs;
  };
.z.ts:{tick[]};
system"t 2000";
/ the executors that run its plans: the same gateway, as the login exec.q holds to plans
if[`exec in key o;
  ea:":" vs last "=" vs first o`exec;
  ep:{$[x like "env:*";getenv`$4_x;x]} $[`execpass in key o;first o`execpass;"env:EXEC_PASS"];
  qsp.executors (enlist`gw)!enlist ([host:ea 0;port:"J"$ea 1;login:`$$[`execlogin in key o;first o`execlogin;"qsp"];pass:ep])];
tick[];
qsp.serve p;
/ the gateway's answers arrive on the handle this process opened to it: taken here, before qsp's own
/ handler, which polices what users send
.compiler.ps:.z.ps;
.z.ps:{[x] if[(.z.w=gwh)and(`.exec.done)~first x;:answer . 1_x]; :.compiler.ps x;};
.compiler.pc:@[get;`.z.pc;{{[h]}}];
.z.pc:{[h] if[h=gwh;gwh::0Ni;pending[srcs]:0N]; :.compiler.pc h;};
-1"ticker compiler on ",string[system"p"],": ",string[count c]," catalogue rows, executors ",(", " sv string distinct c`via),
  "; asking each source what it holds, every 2 seconds until it answers";
