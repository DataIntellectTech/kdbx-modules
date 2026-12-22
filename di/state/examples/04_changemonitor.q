/ is anyone changing this process while it runs?
/ watch only the code, config and system settings (zero-impact capture-time filtering), and use
/ single-pass checkpointsnap on a timer to record a timestamped changelog with readable diffs
/   q examples/04_changemonitor.q -q

st:use`di.state;

/ the service: a data table that grows, and an API. The changes below are made by .mon.simulate
/ so the script runs on its own; in a real process they come from people and other code
trade:([]time:`timestamp$();sym:`symbol$();price:`float$());
.api.lastprice:{[s] :exec last price from trade where sym=s;};

/ ignore hot data and monitor internals at capture time (never touched, hashed or retained)
st.ignore`trade`.mon;
/ keep a bounded ring buffer of saved checkpoints
st.configure enlist[`maxstates]!enlist 10;

.mon.ticks:0;

.mon.check:{[]
  / single-pass checkpoint: captures once, diffs against previous, appends to st.changelog[]
  sn:`$"tick_",string .mon.ticks;
  r:st.explain st.collapse st.checkpointsnap sn;
  if[count r;
    -1 string[.z.t]," ",", "sv{[n;c;d] :string[n]," ",string[c]," (",d,")";}'[r`name;r`change;r`detail];
    ];
  };

/ what happens to the process each tick: new data always, and now and then a change
.mon.simulate:{[n]
  `trade insert(.z.p;rand`a`b`c;rand 100f);
  if[n=2;.api.lastprice:{[s] :exec last price from trade where sym=s,price>0;}];
  if[n=3;system"P 4"];
  if[n=4;tmp::42];
  if[n=5;delete tmp from`.];
  };

.z.ts:{[x]
  .mon.ticks+:1;
  .mon.simulate .mon.ticks;
  .mon.check[];
  if[.mon.ticks=6;
    -1"\n== changelog";
    show select ts,snap,name,kind,change,detail from st.changelog[];
    -1"\n== saved snapshots metadata";
    show select name,mode,nvars,dur from st.snapshots[];
    -1"\ntrade has ",string[count trade]," rows - never touched by capture";
    exit 0];
  };

/ listen on a port, as a service would: without one, q exits after the first timer tick when
/ stdin is not a terminal (in CI, or with </dev/null)
system"p 0W";
system"t 200";
st.setsnapshot`init;
