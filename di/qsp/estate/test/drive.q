/ a client of the test estate's compiler: each query sent as a gateway sends one, synchronously,
/ then all of them at once asynchronously, and what came back saved to OUT with what the queries
/ give on the data in this process. The compiler runs each at the gateway's executor and answers
/ as execasr does anywhere: the client sends one message, whatever the estate
/   q drive.q -compiler PORT -out FILE
o:.Q.opt .z.x;
here:{[f] d:$[count i:where f="/";(1+last i)#f;"./"]; if["/"<>first d;d:system["cd"],"/",d]; :d;} string .z.f;
system"l ",here,"data.q";
h:hopen `$"::",(first o`compiler),":gw:x";
D:string .z.D;
qs:("select n:count sym, v:sum size by sym from trade where date=",D;
  "(select sym, size from trade where date=",D,") lj select by sym from inst";
  "select n:count sym by sym from trade where date=",D,", size>1000");
/ what each gives on the data, with the user's row filter, sym in `a`b, written in
ex:(select n:count sym, v:sum size by sym from trade where sym in `a`b;
  (select sym, size from trade where sym in `a`b) lj select by sym from inst;
  select n:count sym by sym from trade where sym in `a`b, size>1000);
sync:{h(`.qsp.execasr;x;`u1)} each qs;
out:hsym`$first o`out;
got:(count qs)#enlist (::);
fin:{[] out set `sync`async`expected!(sync;got;ex); exit 0;};
/ the compiler's async replies: (`.qsp.reply;id;(ok;answer))
.z.ps:{[x] if[`.qsp.reply~first x;got[x 1]:x[2] 1; if[not any (::)~/:got;fin[]]]};
{[i;q] neg[h](`.qsp.async;i;(`.qsp.execasr;q;`u1))}'[til count qs;qs];
/ an answer that never comes: save what there is
.z.ts:{if[.z.p>start+0D00:00:30;fin[]]};
start:.z.p;
system"t 500";
