/ a minimal deferred-sync gateway, as the ticker's gwOld.q is: a sync request is deferred (-30!),
/ its parts go to the backends async, each calls reply back, and the caller is answered when all
/ are in. exec.q builds on this request table (id, pc, pn, pr, pt, pp, send, reply, done) and on
/ ports and h, then is loaded last
/   q gw.q -p PORT -ports d1=P1,d2=P2 -plankeys DIR -agents agq
o:.Q.opt .z.x;
ports:(!/) flip {(`$x 0;"J"$x 1)} each "=" vs/: "," vs first o`ports;
h:key[ports]!count[ports]#0Ni;
conn:{[p] if[null h p;h[p]:hopen ports p]; :h p;};
pc:pn:pr:pt:pp:(`long$())!();
id:0;
route:{[x] :$[`query~first x;enlist (1_x),(::);'"unknown api ",.Q.s1 first x];};
run:{[q;i;p] (neg .z.w)(`reply;i;p;@[{(1b;value x)};q;{(0b;x)}])};
send:{[i;p;q;f] (neg conn p)(run;q;i;p)};
.z.pg:{[x]
  -30!(::);
  parts:@[route;x;{(0b;x)}];
  if[0b~first parts;:finish[.z.w;1b;last parts]];
  id::id+1;
  pc[id]:.z.w;pn[id]:count parts;pr[id]:();pt[id]:.z.p;pp[id]:parts;
  send[id]./:parts;
  };
reply:{[i;p;r]
  if[not i in key pc;:()];
  if[not first r;:done[i;1b;last r]];
  pr[i],:enlist pp[i][pp[i][;0]?p;2] last r;
  pn[i]-:1;
  if[0=pn i;done[i;0b;(uj/)pr i]];
  };
done:{[i;e;r] c:pc i; pc::pc _ i; pn::pn _ i; pr::pr _ i; pt::pt _ i; pp::pp _ i; finish[c;e;r];};
finish:{[c;e;r] @[-30!;(c;e;r);{}];};
here:{[f] d:$[count i:where f="/";(1+last i)#f;"./"]; if["/"<>first d;d:system["cd"],"/",d]; :d;} string .z.f;
system"l ",here,"../exec.q";
