/ decisions made on secondary threads:   q di/qsp/test/threads.q -s 2 [-q]
/ q refuses a write to a global off the main thread, so what a decision records there - the audit
/ log, maxqueries' count, a kept receipt - is left to the main thread. test.csv runs this, as q
/ enables secondary threads only from the command line. Prints one line per check, name|result:
/ "ok", or what went wrong

.Q.m.SP:(enlist {[f] $[count i:where f="/";(1+last i)#f;"./"],"../../../"} string .z.f),.Q.m.SP;
qsp:use`di.qsp;
system"l ",.Q.m.mp[`di.qsp],"/test.q";

out:();
check:{[n;f] r:@[{x[]; :"ok";};f;{"signalled: ",x}]; out,::enlist string[n],"|",r;};
same:{[a;b;m] if[not a~b;'m," - main: ",(-3!a),", thread: ",-3!b];};
q:"select from trade";
/ f called n times on the secondary threads: each result, or the refusal. peach runs a list of one
/ on the main thread, so it is always given at least two
onthreads:{[f;n] :n#{[f;x] @[f;x;{"refused: ",x}]}[f] peach til 2|n;};

check[`threads;{[] if[2>system"s"; '"needs -s 2, has -s ",string system"s"];}];

check[`run;{[]
  m:qsp.run[P;`llmu;q];
  r:onthreads[{qsp.run[P;`llmu;q]};4];
  same[4#enlist m;r;"run on a thread answered differently"];
  }];

check[`refusal;{[]
  r:onthreads[{qsp.run[P;`llmu;"select pnl from trade"]};2];
  same[2#enlist "refused: qsp: unknown or not-permitted column: pnl";r;"a refusal lost its reason"];
  }];

check[`runx;{[]
  same[qsp.runx[P;`llmu;q];first onthreads[{qsp.runx[P;`llmu;q]};1];"runx on a thread answered differently"];
  }];

check[`compilefinalize;{[]
  f:{pl:qsp.compile[P;`llmu;q]; :qsp.finalize[P;pl;eval pl`expr;::];};
  r:first onthreads[f;1];
  if[not 99h=type r; '"finalize on a thread gave no receipt: ",-3!r];
  if[not `llmu~r`user; '"the receipt names ",-3!r`user];
  }];

check[`runr;{[]
  r:first onthreads[{qsp.runr[P;`llmu;q;::]};1];
  if[not `ok~r`status; '"runr on a thread: ",-3!r];
  same[qsp.run[P;`llmu;q];r`result;"runr's result"];
  / issued and returned, and not kept: the main thread alone keeps receipts
  e:@[qsp.receipt[r[`receipt;`id]];`llmu;{x}];
  if[not $[10h=type e;e like "*no receipt*";0b]; '"a receipt issued on a thread was kept: ",-3!e];
  }];

/ the audit log is the main thread's: a thread's decisions go to the sink alone
check[`audit;{[]
  f:hsym`$"/tmp/qspthreads",string[.z.i],".txt";
  h:hopen f;
  qsp.auditsink {[h;d] neg[h] string d`decision;}[h];
  n:count qsp.audit[];
  onthreads[{qsp.run[P;`llmu;q]};3];
  onthreads[{qsp.run[P;`llmu;"select pnl from trade"]};2];
  a:count qsp.audit[];
  qsp.auditsink (::);
  hclose h;
  s:read0 f;
  hdel f;
  if[not n=a; '"a thread's decision reached the audit log"];
  if[not (`allowed`allowed`allowed`denied`denied)~asc `$s; '"the sink was handed ",-3!s];
  }];

/ maxqueries: a thread checks the cap against what the main thread recorded, and adds nothing to it
check[`maxqueries;{[]
  pq:qsp.configure[P;([maxqueries:2])];
  r:onthreads[{[pq;x] qsp.run[pq;`junior;q]}[pq];3];
  if[any 10h=type each r; '"a thread was rate limited before any query was recorded: ",-3!r];
  qsp.run[pq;`junior;q]; qsp.run[pq;`junior;q];
  r:first onthreads[{[pq;x] qsp.run[pq;`junior;q]}[pq];2];
  if[not r like "refused: qsp: rate limit: 2 queries*"; '"the cap did not hold on a thread: ",-3!r];
  }];

-1 out;
exit 0;
