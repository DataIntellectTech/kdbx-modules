/ generic process entry point, loaded via QINIT or bin/torqx.sh
/ usage: torqx -proctype hdb -procname hdb1   (explicit identity)
/        torqx -p 5560                         (identity from process.csv by listening port)
/        torqx -p 5560 -norun                  (skip the proctype's .run hook)
/        q $TORQXHOME/di/torq/bin/torqx_init.q -proctype hdb -procname hdb1 -stoponerror   (run as a script: stop at an init error)
/ -proctype and -procname are both-or-neither

params:.Q.opt .z.x;
proctype:$[`proctype in key params;`$first params`proctype;`];
procname:$[`procname in key params;`$first params`procname;`];
norun:`norun in key params;

/ -stoponerror only stops at the error when this file is run as a script, where .z.f is set
isscript:0<count string .z.f;
stoponerror:`stoponerror in key params;
ignoredmsg:"torqx: -stoponerror ignored under QINIT; run as a script: q $TORQXHOME/di/torq/bin/torqx_init.q ";
if[stoponerror and not isscript;-2 ignoredmsg,"-proctype <type> -procname <name> -stoponerror"];
stoponerror:stoponerror and isscript;

tq:use`di.torq;
overrides:$[norun;enlist[`norun]!enlist 1b;()!()];

trapinit:{[args]
  / runs init trapped: logs the error and stack trace, then exits 3 rather than leave a half-started process listening
  :.Q.trp[{(tq`init) . x};args;{-2 "torqx: init failed: ",x,"\n",.Q.sbt y;exit 3}];
  };

rawinit:{[args]
  / runs init untrapped: an init error stops at the failing line with a q)) prompt
  :(tq`init) . args;
  };

result:(trapinit;rawinit)[stoponerror] (proctype;procname;overrides);

-1 "torqx: started ",(string result`proctype)," ",string result`procname;
