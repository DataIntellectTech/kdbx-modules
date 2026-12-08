/ library for generating tickerplant-style upd messages (and optional timer calls) from historical data
/ converted from TorQ code/common/datareplay.q

\l ::datareplay.q

/ module version from the VERSION file, checked by di.torq.depcheck
version:first read0`:::VERSION;

/ set to 1b by init; tablestodatastream refuses to run until then
initialised:0b;

init:{[deps]
  / deps - `log!(logdict) where logdict is `info`warn`error!({[c;m]};{[c;m]};{[c;m]})
  / example: dr.init[(use`di.util.log)`logdict]
  if[99h<>type deps;'"di.datareplay: deps must be a dict with a `log key - see di.util.log"];
  if[not `log in key deps;'"di.datareplay: log dependency is required; pass `info`warn`error functions keyed on `log - see di.util.log"];
  if[99h<>type deps`log;'"di.datareplay: log dependency must be a dict of `info`warn`error functions"];
  if[not all `info`warn`error in key deps`log;'"di.datareplay: log dict must have `info`warn`error keys"];
  .z.m.loginfo:deps[`log]`info;
  .z.m.logwarn:deps[`log]`warn;
  .z.m.logerr:deps[`log]`error;
  .z.m.initialised:1b;
  .z.m.loginfo[`init;"di.datareplay initialised"];
  };

export:([init;tablestodatastream;version]);
