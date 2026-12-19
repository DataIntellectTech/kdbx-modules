/ backfill.q - write trading days of history into the ticker stack's HDB, as code/feed.q would have
/ produced them and r.q's end of day would have written them
/   q backfill.q [-ticker DIR] [-days 5] [-seed 42] [-hdbport 5012] -q
/ -ticker  the ticker repository (default $TICKER, else ~/projects/ticker); writes DIR/data/hdb
/ -days    how many weekdays before today (default 5). Each run rewrites those partitions
/ -seed    the random seed; each day is seeded from it, so a day is the same on every run
/ -hdbport the running HDB, told to reload when the partitions are written (0: none)
/ Also writes coverage, a splayed table in the HDB's root, for compliance to read: which clients
/ each trader covers, copied from the policy's own (examples/ticker/policy/defs.q)
/ The schema is code/tick/sym.q's: time is a timespan, the local time of day the tickerplant
/ stamped. Every symbol column is enumerated against the HDB's sym file, as .Q.en does at end of
/ day, and each table is sorted by sym with `p#

o:.Q.opt .z.x;
T:$[`ticker in key o;first o`ticker;count getenv`TICKER;getenv`TICKER;getenv[`HOME],"/projects/ticker"];
hdb:hsym`$T,"/data/hdb";
nd:$[`days in key o;"J"$first o`days;5];
seed:$[`seed in key o;"J"$first o`seed;42];
hport:$[`hdbport in key o;"J"$first o`hdbport;5012];
/ weekdays before today: date mod 7 is 0 on a Saturday and 1 on a Sunday
dates:asc nd#{x where 1<x mod 7} .z.D-1+til 7+2*nd;

/ ------------------------------------------------------------------ feed.q's market and venues
syms:`AAPL`MSFT`AMZN`GOOG`META`NVDA`TSLA`JPM;
open0:syms!190 420 180 170 500 120 250 200f;
lit:`XNAS`XNYS`BATS`ARCA`EDGX`EDGA; dark:enlist`UBS_PIN; venues:lit,dark;
fee:{[v;l]$[v in dark;0.001;v=`EDGA;(0.002 -0.0015)"AR"?l;(-0.002 0.003)"AR"?l]};   / $/share: maker-taker, EDGA inverted, dark midpoint fee
fr:{[v]$[v in dark;0.3;0.8]};                                                         / fill probability of one child route
sgn:{(1 -1)`BUY`SELL?x};

/ the trading day, 09:30 to 16:00 local, as tick.q stamps it: a timespan
t0:0D09:30; span:0D06:30;
at:{[n] t0+"n"$"j"$asc n?"j"$span};

/ the schema, from code/tick/sym.q
quote:([]time:`timespan$();sym:`symbol$();bid:`float$();ask:`float$();bsize:`long$();asize:`long$();quoteId:`long$());
trade:([]time:`timespan$();sym:`symbol$();price:`float$();size:`long$();venue:`symbol$();tradeId:`long$());
orders:([]time:`timespan$();sym:`symbol$();orderId:`long$();clientId:`symbol$();side:`symbol$();qty:`long$();algo:`symbol$();limitPx:`float$();arrivalPx:`float$();startTime:`timespan$();endTime:`timespan$();status:`symbol$());
routes:([]time:`timespan$();sym:`symbol$();orderId:`long$();childId:`long$();venue:`symbol$();side:`symbol$();price:`float$();qty:`long$();status:`symbol$());
execs:([]time:`timespan$();sym:`symbol$();orderId:`long$();childId:`long$();execId:`long$();side:`symbol$();price:`float$();qty:`long$();venue:`symbol$();liquidity:`char$();bid:`float$();ask:`float$();fee:`float$());
schema:`quote`trade`orders`routes`execs!(quote;trade;orders;routes;execs);

/ ids are unique across days: a day's ids start at its day number times 10 million. The live
/ feed's start at 1000 times the millisecond of the day, far above these
idbase:{[d] 10000000*`long$d-2026.01.01};

/ ------------------------------------------------------------------ one day
/ quotes: each name's mid a random walk from px, +/-2 bps a quote as in feed.q; 1-3 cent spreads
quotes:{[d;px]
  n:12000+rand 1000;
  q:raze {[px;s;n] m:px[s]*prds 1+0.0002*n?-1 1f; sp:0.01*1+n?3;
    ([]time:at n;sym:n#s;bid:m-sp%2;ask:m+sp%2;bsize:100*1+n?10;asize:100*1+n?10)}[px]'[syms;n+count[syms]?500];
  q:`time xasc q;
  :update quoteId:idbase[d]+til count q from q;
  };

/ trades: at the prevailing mid, a cent either side, on any venue
trades:{[d;q]
  n:14000+rand 4000;
  t:([]time:at n;sym:n?syms);
  t:aj[`sym`time;t;select time,sym,mid:0.5*bid+ask from q];
  :select time,sym,price:mid+0.01*n?-1 1,size:100*1+n?5,venue:n?venues,tradeId:idbase[d]+til n from t;
  };

/ the prevailing quote for name s at time t, from book b (sym -> its quotes, time-sorted)
touch:{[b;s;t] x:b s; i:0|x[`time] bin t; :(x[`bid] i;x[`ask] i);};

/ parent orders, worked by feed.q's algo: a child route whenever the order is behind its linear
/ schedule, checked every 1-3 seconds; up to 500 shares a child; a lit venue fills 80% of routes,
/ the dark pool 30%; a route that would breach the client's limit is not sent

/ one check of an order being worked, c the order: a child route if it is behind its schedule and
/ within its limit, the route's fill or cancel, then the time of the next check. y is the state
/ the check moves on: filled, t (this check), last0 (the last fill), cid, xid and the R and E rows
fill:{[b;c;y]
  if[y[`filled]<c[`qty]*1&(y[`t]-c`s0)%c[`e0]-c`s0;
    ch:(c[`qty]-y`filled)&100*1+rand 5; v:rand venues; lq:$[v in dark;"M";rand"AR"];
    ba:touch[b;c`s;y`t]; m:avg ba;
    p:$["M"=lq;m;"R"=lq;ba c[`sg]>0;ba c[`sg]<0];  / crossing pays the far side (a buy, the ask), resting earns the near side
    if[(null c`lim)or(c[`sg]*p)<=c[`sg]*c`lim;
      y[`cid]+:1;
      y[`R],:enlist (y`t;c`s;c`oid;y`cid;v;c`sd;p;ch;`NEW);
      tf:y[`t]+"n"$1e6*1+rand 50;                         / 1-50ms to the venue's answer
      $[rand[1f]<fr v;
        [y[`xid]+:1;                                     / the touch the price was set from
         y[`E],:enlist (tf;c`s;c`oid;y`cid;y`xid;c`sd;p;ch;v;lq;ba 0;ba 1;ch*fee[v;lq]);
         y[`R],:enlist (tf;c`s;c`oid;y`cid;v;c`sd;p;ch;`FILLED);
         y[`filled]+:ch; y[`last0]:tf];
        y[`R],:enlist (tf;c`s;c`oid;y`cid;v;c`sd;p;ch;`CANCELLED)]]];
  y[`t]+:"n"$1e9*1+rand 2f;
  :y;
  };

/ one parent order, k: from w - the O, R and E rows so far and the last ids used - to w with this
/ order's rows. It is worked from its start, checked until it is filled or its end time passes.
/ Orders are made one after another, so the random draws, and the data, are as feed.q's run
order:{[d;b;st;w;k]
  oid:w[`oid]+1; s:rand syms; sd:rand`BUY`SELL; sg:sgn sd; c:rand`C1`C2`C3; qty:100*10+rand 90; a:rand`VWAP`TWAP`POV`IS;
  s0:st oid-1+idbase d; e0:s0+"n"$60e9*1+rand 3f;
  ba:touch[b;s;s0]; arr:avg ba;
  lim:$[0=rand 3;arr*1+0.01*sg;0n];
  o:(s;oid;c;sd;qty;a;lim;arr;s0;e0);
  w[`O],:enlist (enlist s0),o,`NEW;
  y:fill[b;`s`sd`sg`oid`qty`lim`s0`e0!(s;sd;sg;oid;qty;lim;s0;e0)]/[
    {[qty;e0;y] (y[`filled]<qty)and e0>=y`t}[qty;e0];
    `filled`t`last0`cid`xid`R`E!(0;s0+"n"$1e9*1+rand 2f;0Nn;w`cid;w`xid;w`R;w`E)];
  w[`O],:enlist $[y[`filled]=qty;(enlist y`last0),o,`FILLED;(enlist e0),o,`CANCELLED];
  :`O`R`E`oid`cid`xid!(w`O;y`R;y`E;oid;y`cid;y`xid);
  };

work:{[d;q]
  b:{[q;s] select time,bid,ask from q where sym=s}[q] each syms!syms;
  n:280+rand 60;
  st:t0+"n"$"j"$asc n?"j"$0D06:20;
  w:order[d;b;st]/[`O`R`E`oid`cid`xid!(0#orders;0#routes;0#execs;idbase d;idbase d;idbase d);til n];
  :`orders`routes`execs!(`time xasc w`O;`time xasc w`R;`time xasc w`E);
  };

/ ------------------------------------------------------------------ write
/ as r.q's end of day: sorted by sym (stably, so time order within a name), enumerated, `p#sym
writepart:{[d;t;x] (` sv .Q.par[hdb;d;t],`) set @[.Q.en[hdb] `sym xasc x;`sym;`p#]; :count x;};

px:open0;
counts:();
{[d]
  system"S ",string seed+`long$d-2026.01.01;
  q:quotes[d;px];
  px::exec last 0.5*bid+ask by sym from q;              / the next day opens where this one closed
  tb:`quote`trade!(q;trades[d;q]);
  tb,:work[d;q];
  n:writepart[d]'[key tb;value tb];
  counts,::enlist (enlist[`date]!enlist d),key[tb]!n;
  }each dates;

/ which clients each trader covers: the policy's table, which the trader role's row filter reads
system"l ",({$[count i:where x="/";(last i)#x;"."]} string .z.f),"/policy/defs.q";
(` sv hdb,`coverage`) set .Q.en[hdb] coverage;

-1 "wrote ",string[count dates]," days to ",1_string hdb;
show counts;

/ tell the running HDB to load the new partitions
if[hport>0;
  h:@[hopen;hport;{-2"no HDB on port ",string[hport],": restart it to see the new partitions";0Ni}];
  if[not null h;h"\\l .";-1"HDB on ",string[hport]," reloaded: ",.Q.s1 h"(count .Q.pv;first .Q.pv;last .Q.pv)";hclose h]];
exit 0;
