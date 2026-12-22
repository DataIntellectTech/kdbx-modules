/ why does this process behave differently from that one?
/ save a hybrid snapshot of a reference process to disk, then compare another process against it.
/ Two real processes always differ in their data, start time and port, so the comparison is
/ narrowed to what can explain different behaviour: config and system settings
/   q examples/03_configdrift.q -save /tmp/prod.st -q                 on the reference process
/   q examples/03_configdrift.q -compare /tmp/prod.st -env uat -q     on the one to check

st:use`di.state;
.ex.here:{[p] :$[count i:where p="/";(1+last i)#p;"./"];}string .z.f;
.ex.opt:.Q.opt .z.x;

/ leave out this script's own names and the module handle
st.ignore`.ex`st;

system"l ",.ex.here,"fixtures/app.q";

if[`save in key .ex.opt;
  / the snapshot holds everything: small values detached, the trade table only fingerprinted
  st.setsnapshot`prod;
  p:st.savestate[first .ex.opt`save;`prod];
  -1"saved hybrid snapshot of the ",string[.cfg.env]," process to ",1_string p;
  exit 0];

if[`compare in key .ex.opt;
  st.loadstate[first .ex.opt`compare;`reference];
  st.setsnapshot`here;

  -1"== everything that differs, per namespace";
  show st.summary st.comparestate[`reference;`here];

  / report-time filtering: watch config and system settings, and leave out the settings that
  / differ between any two processes (port, working directory)
  st.watch`.cfg,`$"\\";
  st.ignore`$("\\p";"\\cd");
  -1"\n== config and system settings only";
  show select ns,name,kind,change,detail from st.explain st.comparestate[`reference;`here];
  exit 0];

-2"usage: q 03_configdrift.q [-save file | -compare file] [-env prod|uat]";
exit 1;
