/ di.torq.proc.hdb - mounts an hdb directory and reloads it

/ shared config helpers - see di.util.cfg
cfg:use`di.util.cfg;
datahome:cfg`datahome;

/ resolve dir (symbol or string, with or without a leading colon) to an absolute file symbol; a relative dir joins TORQXDATAHOME, else TORQXAPPHOME
resolvedir:{[dir] `$":",(cfg`resolvedir)[datahome[];dir]}

init:{[config;deps]
  if[not `log in key deps;'"di.torq.proc.hdb: log dependency is required - see di.util.log"];
  .z.m.log:deps`log;
  .z.m.dir:resolvedir config`dir;
  .z.m.log[`info][`hdb;"mounting hdb from ",string .z.m.dir];
  / as TorQ, a failed mount (e.g. a dir the wdb has not created yet) is logged and the hdb starts with no tables;
  / reload mounts it once it exists
  @[system;"l ",1_string .z.m.dir;{[e] .z.m.log[`error][`hdb;"failed to mount ",(1_string .z.m.dir),": ",e,". Starting with no tables"]}];
  .z.m.log[`info][`hdb;"loaded tables: ",", " sv string tables[]];
  / publish reload at root for IPC callers
  set[`.hdb.reload;reload];
  set[`.proc.getattributes;getattributes];
  }

reload:{[]
  .z.m.log[`info][`hdb;"reloading hdb from ",string .z.m.dir];
  system "l ",1_string .z.m.dir;
  }

/ attributes advertised to a gateway as .proc.getattributes: the partitions loaded, the root tables and each one's columns
getattributes:{[] t:tables`.; `partition`tables`schema!(@[value;`.Q.pv;`date$()];t;t!{cols `.[x]} each t)}
