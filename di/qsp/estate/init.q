/ di.qsp.estate - a compiler's executors: sealed plans sent to the processes that run them
/   executors[d]       d: via -> ([host;port;login;pass]), the executor of each class the catalogue
/                      names; () for none
/   run[s;cb]          run sealed plan s at its executor, its steps side by side: cb[(1b;(att;v))],
/                      att the attested result (a dictionary of them, step id -> attested, for a
/                      plan of steps) and v its value, or cb[(0b;message)]. Nothing waits
/   runsync[s]         the same, waiting for the answer
/   isreply[w;x]       is x, from handle w, an executor's answer to a plan run sends?
/   incoming[x]        ...then give it to the plan waiting for it
/   dropped[w]  expire[t]
/ A compiler (qsp.planner) holds the policy and no data. A query is compiled there into a sealed
/ plan, run here by the executor its via names - a gateway with exec.q - and its answer, attested
/ by the executor (value, hash, sig), is finalized there for the receipt. A plan whose rows are
/ in several processes has steps: each is sent at once, the executor runs them side by side, and
/ the glue - the query's own tree with each read replaced by its step's value - is evaluated here
/ on what they return. Plans go as (`planasync;id;p), answered (`.exec.done;id;ok;result), so the
/ compiler serves others while executors work

planning:use`..plan;

E:(`symbol$())!();         / via -> where its executor is
handles:()!();             / address -> open handle, opened on first use and again after a drop
pending:(`long$())!();     / call id -> callback
waitingon:(`long$())!`int$();
sentat:(`long$())!`timestamp$();
nextid:0;
/ plans of steps in flight: gather id -> step ids, their results so far, how many are still out
stepsin:(`long$())!();
sgid:0;

executors:{[d]
  if[0=count d;.z.m.E:(`symbol$())!();:E];
  if[not 99h=type d;'"qsp: executors takes a dictionary: via -> ([host;port;login;pass])"];
  if[not 11h=type key d;'"qsp: an executor's class (via) is a symbol"];
  ok:{$[99h=type x;all `host`port`login in key x;0b]} each value d;
  if[not all ok;'"qsp: an executor is ([host;port;login;pass])"];
  .z.m.E:(key d)!{[x] ([host:x`host;port:x`port;login:x`login;pass:$[`pass in key x;x`pass;""]])} each value d;
  :E;
  };
list:{[] :E;};

/ ------------------------------------------------------------------ connections
addr:{[e] :`$":",e[`host],":",string[e`port],":",string[e`login],":",e`pass;};
connect:{[e]
  a:addr e;
  if[a in key handles;:handles a];
  h:@[hopen;(a;5000);{[e;m] '"exec: cannot reach the executor at ",e[`host],":",string[e`port]," (",m,")"}[e]];
  .z.m.handles[a]:h;
  :h;
  };
dropped:{[w]
  if[not w in value handles;:()];
  .z.m.handles:(where handles=w) _ handles;
  fail[;"exec: the executor closed the connection"] each where w=waitingon;
  };

/ ------------------------------------------------------------------ replies
forget:{[id] .z.m.pending:(enlist id) _ pending; .z.m.waitingon:(enlist id) _ waitingon; .z.m.sentat:(enlist id) _ sentat;};
/ a callback that fails is run again on the failure, so the request it serves is still answered
safely:{[cb;a] @[cb;a;{[cb;e] @[cb;(0b;"qsp: ",e);{}]}[cb]];};
reply:{[id;a] if[not id in key pending;:()]; cb:pending id; forget id; safely[cb;a];};
fail:{[id;m] if[not id in key pending;:()]; cb:pending id; forget id; safely[cb;(0b;m)];};
expire:{[t] ids:where sentat<.z.p-t; fail[;"exec: the executor did not answer in ",string t] each ids; :count ids;};

isreply:{[w;x]
  if[not w in value handles;:0b];
  if[not (type x) in 0 11h;:0b];
  :(4=count x)and(first x)~`.exec.done;
  };
incoming:{[x] :reply[x 1;(x 2;x 3)];};

/ plan p to executor e, asynchronously: cb gets (1b;attested result) or (0b;message)
send:{[e;p;cb]
  h:@[connect;e;{(::)}];
  if[(::)~h;:cb (0b;"exec: cannot reach the executor at ",e[`host],":",string e`port)];
  id:.z.m.nextid+:1;
  .z.m.pending[id]:cb; .z.m.waitingon[id]:h; .z.m.sentat[id]:.z.p;
  r:@[{neg[x] y;1b}[h];(`planasync;id;p);{0b}];
  if[not r;forget id;:cb (0b;"exec: could not send to the executor")];
  };

/ ------------------------------------------------------------------ running a plan

/ the glue of plan s evaluated here on its steps' attested results att: step id -> result. The
/ glue reads nothing: the compiler made it from the query's tree, each read replaced by
/ (`.qsp.step;id), wrapped in the result's bounds. (1b;value) or (0b;message)
glue:{[s;att] :@[{(1b;eval x)};planning.fillsteps[(key att)!{x`value} each value att;s`glue];{(0b;x)}];};
msgof:{[m] :$[99h=type m;m`reason;10h=type m;m;-3!m];};

run:{[s;cb]
  if[not s[`via] in key E;:cb (0b;"exec: no executor for ",string s`via)];
  e:E s`via;
  if[0=count s`steps;:send[e;s;{[cb;x] cb $[x 0;(1b;(x 1;x[1]`value));(0b;msgof x 1)]}[cb]]];
  g:.z.m.sgid+:1;
  n:count s`steps;
  .z.m.stepsin[g]:([ids:key s`steps;got:n#enlist (::);left:n]);
  {[s;cb;g;e;i;p] send[e;p;{[s;cb;g;i;x] stepdone[s;cb;g;i;x]}[s;cb;g;i]]}[s;cb;g;e]'[til n;value s`steps];
  };
stepdone:{[s;cb;g;i;x]
  if[not g in key stepsin;:()];
  / the first step to fail fails the plan; the others' answers are then ignored
  if[not x 0;.z.m.stepsin:(enlist g) _ stepsin;:cb (0b;msgof x 1)];
  .z.m.stepsin[g;`got;i]:x 1;
  .z.m.stepsin[g;`left]-:1;
  if[0<stepsin[g;`left];:()];
  st:stepsin g;
  .z.m.stepsin:(enlist g) _ stepsin;
  att:st[`ids]!st`got;
  v:glue[s;att];
  cb $[v 0;(1b;(att;v 1));(0b;msgof v 1)];
  };

/ the same, synchronously: each step run by the executor in turn
runsync:{[s]
  if[not s[`via] in key E;:(0b;"exec: no executor for ",string s`via)];
  e:E s`via;
  one:{[e;p] r:@[{(1b;connect[x] y)}[e];(`plan;p);{(0b;x)}]; :$[r 0;r;(0b;msgof r 1)];};
  if[0=count s`steps;x:one[e;s];:$[x 0;(1b;(x 1;x[1]`value));x]];
  rs:one[e] each value s`steps;
  if[not all rs[;0];:first rs where not rs[;0]];
  att:(key s`steps)!rs[;1];
  v:glue[s;att];
  :$[v 0;(1b;(att;v 1));(0b;msgof v 1)];
  };

export:([executors;list;run;runsync;isreply;incoming;dropped;expire]);
