/ make sample.json for the changelog viewer: a service audited with st.audit, and a client that
/ connects as four users and changes it over about 15 seconds. The data is real di.state output
/   q viewer/sample.q -q                       writes viewer/sample.json
/   q viewer/sample.q -out /tmp/cl.json -q     writes it elsewhere
/ the same file is the client when started with -client port

o:.Q.opt .z.x;

/ ------------------------------------------------------------------ client

/ wait s seconds without blocking on the terminal
wait:{[s] t:.z.p+`timespan$1e9*s;while[.z.p<t;]};

if[`client in key o;
  p:first o`client;
  h:{[p;u] :hopen`$"::",p,":",u,":pw";}[p]each`alice`bob`ops`deploy`risk!("alice";"bob";"ops";"deploy";"risk");
  / (user;sync?;query;seconds to wait after)
  steps:(
    (`alice;1b;".api.quote`a";0.6);
    (`alice;1b;".cfg.limits[`maxqty]:2500";0.9);
    (`risk;0b;".cfg.limits[`maxpx]:450f";1.2);
    (`bob;1b;".api.quote:{[s] :exec max price from trade where sym=s;}";0.7);
    (`alice;1b;".api.quote`b";0.4);
    (`ops;1b;"system\"t 500\"";1.1);
    (`deploy;1b;".api.vwap:{[s]\n  t:select from trade where sym=s,size>0;\n  :exec size wavg price from t;\n  }";0.5);
    (`deploy;1b;"`.cfg.instruments upsert(`d;`NYSE;100)";1.3);
    (`risk;0b;".cfg.limits[`maxpx]:500f";0.8);
    (`bob;1b;".api.debug:{[x] -1 .Q.s x;}";0.6);
    (`alice;1b;(set;`.cfg.mode;`maintenance);1.4);
    (`ops;1b;"system\"P 4\"";0.5);
    (`bob;1b;".cfg.retries:5;'`downstream";0.9);
    (`deploy;1b;"update lot:100 from`.cfg.instruments";1.0);
    (`bob;1b;"delete debug from`.api";0.7);
    (`alice;1b;(set;`.cfg.mode;`live);0.6);
    (`ops;1b;"system\"t 1000\"";0.2));
  {[h;s]
    u:s 0;q:s 2;
    $[s 1;@[h u;q;{}];[neg[h u]q;h[u]""]];
    wait s 3;
    }[h]each steps;
  neg[h`alice]".ex.done[]";neg[h`alice][];
  exit 0];

/ ------------------------------------------------------------------ service

st:use`di.state;
here:{[p] :$[count i:where p="/";(1+last i)#p;"./"];}string .z.f;
out:$[`out in key o;first o`out;here,"sample.json"];

trade:([]sym:`a`b`c`a;price:10 20 30 11f;size:100 200 300 400);
.cfg.limits:`maxqty`maxpx!(1000;500f);
.cfg.mode:`live;
.cfg.retries:3;
.cfg.instruments:([sym:`a`b`c]exch:`NYSE`LSE`XETR;tick:1 5 10);
.api.quote:{[s] :exec last price from trade where sym=s;};
.api.vwap:{[s]
  t:select from trade where sym=s;
  :exec size wavg price from t;
  };

st.watch`.api`.cfg,`$"\\";
st.ignore`$("\\p";"\\cd");

.ex.done:{[]
  (hsym`$out)0:enlist st.tojson st.changelog[];
  -1"wrote ",string[count st.changelog[]]," changes to ",out;
  exit 0;
  };

system"p 0W";
.ex.start:.z.p;
.z.ts:{[x] if[.z.p>.ex.start+0D00:01;-2"the client did not finish";exit 1];};
system"t 1000";
st.audit`pg`ps;

system$[.z.o like"w*";"start /B ";""],first[.z.X]," ",here,"sample.q -client ",string[system"p"]," -q",$[.z.o like"w*";"";" </dev/null >/dev/null 2>&1 &"];
