/ exec.q - let an existing gateway run qsp's compiled plans, and only those from the compiler's login.
/ Load it after the gateway's own code; nothing else in the gateway changes, and there is no qsp here.
/   q gw.q -p 5013 -U users.txt      then, at the end of gw.q:  \l exec.q
/   with -plankeys DIR   the plan keys, one 32-byte <kid>.key file each, shared with the compiler
/        -agents a,b     the logins that may send only plans (the compiler's, given to qsp.executors)
/ The gateway is taken to be secured as it is: it authenticates its clients (-U or .z.pw) - else a
/ client could claim an agent's name, or another's - and its backends accept only the gateway.
/ Who else may use it, and how, stays the gateway's own business

/ A plan is ordinary q, already rewritten as its user by the compiler (row filters, columns, bounds).
/ It arrives as (`plan;p), p a dictionary from qsp.plan: id, user, policy, issued, expires, ctx, via,
/ query, rewritten, parts, kid and sig. This reads:
/   parts             ((proc;expr);...) where each piece runs and what it evaluates - the gateway's
/                     own route format, so its routing, timeouts and joining stay as they are
/   id, expires       a plan runs once, and within seconds of being compiled
/ (`planasync;cid;p) is the same plan sent async: the answer comes back as a message (below)
/ The answer to a plan is attested: `value`hash`sig - the result, the SHA-1 of -8! of it as hex, and
/ HMAC-SHA1 of -8!(plan id;hash) under the key that signed the plan. Only a holder of the key can
/ make one, so the compiler's receipt is for what this gateway returned, whoever passes it on
/   kid, sig          the key that signed it, and HMAC-SHA1 of -8! of every other field, in order

\d .exec
o:.Q.opt .z.x;
agents:`$"," vs first o`agents;

/ the key ring: every <kid>.key in the directory verifies, so a key rotates by adding a file
ring:{[d] d:hsym `$d; fs:f where (f:key d) like "*.key"; :(`$-4_'string fs)!read1 each ` sv' d,'fs;} first o`plankeys;
/ no key: every plan would be refused. Better not to start
if[0=count ring;-2"exec.q: no plan keys (<kid>.key) in -plankeys ",(first o`plankeys),": give the executor class's key directory";exit 1];

/ HMAC-SHA1, as qsp's receipts compute it
xorb:{[x;y] :0b sv' 8 cut (raze 0b vs' x)<>raze 0b vs' y;};
hmac:{[k;m] k:64#k,64#0x00; :-33!xorb[k;64#0x5c],-33!xorb[k;64#0x36],m;};

/ plan ids already run, kept until they expire
seen:(`guid$())!`timestamp$();

check:{[p]
  if[not 99h=type p;'"exec: not a plan"];
  if[not all `id`expires`parts`kid`sig in key p;'"exec: not a plan"];
  if[not `sig~last key p;'"exec: not a plan"];
  if[not p[`kid] in key ring;'"exec: unknown plan key"];
  if[not p[`sig]~raze string hmac[ring p`kid;-8!-1_p];'"exec: bad signature"];
  if[.z.p>p`expires;'"exec: plan expired"];
  seen::(where seen>.z.p)#seen;
  if[p[`id] in key seen;'"exec: plan already ran"];
  seen[p`id]:p`expires;
  if[not all p[`parts;;0] in key (get `.)`ports;'"exec: plan names a process this gateway does not route to"];
  :p;
  };

\d .

/ a plan's parts go through the gateway's own route, run and reply: nothing else changes. Its
/ backends run `value q`, which applies a list's first item to the rest as they are, so each part
/ goes as (eval;expr). A gateway whose backends eval would pass expr as it is
.exec.route:route;
route:{[x] :$[`plan~first x;{(x 0;(eval;x 1);::)} each .exec.check[x 1]`parts;.exec.route x];};

/ the agents' logins send plans and nothing else: no (`query;proc;q), no getData, nothing async but
/ (`planasync;cid;p). A plan's request is remembered, by the gateway's request id, for its result
/ to be attested
.exec.pg:.z.pg;
.z.pg:{[x]
  if[.z.u in .exec.agents;if[not `plan~first x;'"exec: ",string[.z.u]," may send only signed plans"]];
  i0:id;
  r:.exec.pg x;
  if[(`plan~first x)and id>i0;.exec.att[id]:(x 1)`id`kid];
  :r;};
.exec.ps:@[get;`.z.ps;{{value x}}];
.z.ps:{[x]
  / the backends' replies, on the handles this gateway opened to them (gw.q's h)
  if[.z.w in value h;:.exec.ps x];
  / a plan sent async - from the compiler, or an agent's - is checked as any plan is
  if[`planasync~first x;:.exec.async[.z.w;x 1;x 2]];
  if[.z.u in .exec.agents;:()];
  :.exec.ps x;};

/ the requests whose results are attested: gateway request id -> (plan id;kid)
.exec.att:(`long$())!();
.exec.attest:{[pid;kid;v] h:raze string -33!-8!v; :`value`hash`sig!(v;h;raze string .exec.hmac[.exec.ring kid;-8!(pid;h)]);};

/ async plans: (`planasync;cid;p), the compiler's reports from each source. Checked as a plan is,
/ run through this gateway's own request table - its send, reply, timeout and dropped-backend
/ handling - and answered with (`.exec.done;cid;ok;value) on the caller's handle once every part is
/ in. Nobody waits: not the caller, not the gateway, and a busy process delays only its own answer.
/ This uses gw.q's request table (id, pc, pn, pr, pt, pp, send, done); another gateway needs its own
.exec.cb:(`long$())!();
.exec.async:{[w;cid;p]
  r:@[{(1b;{(x 0;(eval;x 1);::)} each .exec.check[x]`parts)};p;{(0b;x)}];
  if[not r 0;:@[neg w;(`.exec.done;cid;0b;r 1);{}]];
  parts:r 1;
  id::id+1;
  i:id;
  / no sync caller to answer: done's -30! on a null handle is caught, and the answer goes below
  pc[i]:0Ni;pn[i]:count parts;pr[i]:();pt[i]:.z.p;pp[i]:parts;
  .exec.cb[i]:(w;cid);
  .exec.att[i]:p`id`kid;
  send[i]./:parts;
  };
.exec.done0:done;
done:{[i;e;r]
  if[i in key .exec.att;
    a:.exec.att i;
    .exec.att::.exec.att _ i;
    if[not e;
      ar:@[{(1b;.exec.attest . x)};(a 0;a 1;r);{(0b;x)}];
      $[ar 0;r:ar 1;[e:1b;r:"exec: the result could not be attested: ",ar 1]]]];
  if[i in key .exec.cb;
    c:.exec.cb i;
    .exec.cb::.exec.cb _ i;
    @[neg c 0;(`.exec.done;c 1;not e;r);{}]];
  :.exec.done0[i;e;r];
  };
