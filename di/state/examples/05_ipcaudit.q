/ who changed this process over IPC?
/ audit wraps .z.pg and .z.ps so each query that changes watched state is logged with the user,
/ handle and query that did it. This script is the service; it starts a client q process
/ (fixtures/client.q) that connects as two users and changes things
/   q examples/05_ipcaudit.q -q

st:use`di.state;
system"c 25 200";
.ex.here:{[p] :$[count i:where p="/";(1+last i)#p;"./"];}string .z.f;

/ service code and config, plus a hot market data table
trade:([]sym:`a`b;price:10 20f);
.cfg.limits:`maxqty`maxpx!(1000;500f);
.api.quote:{[s] :exec last price from trade where sym=s;};

/ allowlist only code, config, .z handlers and system settings - trade is never walked
st.watch`.api`.cfg`.z,`$"\\";

/ alert callback fired whenever an IPC query changes watched state
.alert.onmutate:{[rows]
  -1"[AUDIT] user=",string[first rows`user]," handle=",string[first rows`handle],
    " changed ",", "sv string rows`name;
  };

/ the client calls this, asynchronously, when it has finished
.ex.done:{[]
  -1"\n== IPC audit changelog";
  show select user,handle,snap,query,name,detail from st.changelog[];
  -1"\n== CSV export, ready for a log shipper";
  -1 each st.tocsv select ts,user,query,name,kind,change,before,after from st.changelog[];
  st.unaudit[];
  exit 0;
  };

/ listen, and give up if the client has not finished in 10 seconds
system"p 0W";
.ex.start:.z.p;
.z.ts:{[x] if[.z.p>.ex.start+0D00:00:10;-2"the client did not finish: is q on the PATH?";exit 1];};
system"t 1000";

st.audit`handlers`mode`onchange!(`pg`ps;`hybrid;.alert.onmutate);

/ start the client with the q binary running this script
.ex.q:first .z.X;
.ex.client:.ex.here,"fixtures/client.q -port ",string[system"p"]," -q";
system$[.z.o like"w*";"start /B ",.ex.q," ",.ex.client;.ex.q," ",.ex.client," </dev/null >/dev/null 2>&1 &"];
