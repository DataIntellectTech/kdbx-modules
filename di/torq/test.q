/ fixture helpers for di.torq's tests, loaded from the repo root, which is on QPATH
/ TORQXAPPCONFIG and TORQXAPPHOME point at a temp fixture; di.util.log, di.timer, di.torq.handlers and di.torq.proc.hdb are real

APPBASE:"/tmp/di_torq_k4unit_app"
HDBDIR:APPBASE,"/hdb"
TESTPROCNAME:`k4unittestproc
TESTPROCFILE:APPBASE,"/code/processes/",string[TESTPROCNAME],".q"
QBIN:first system "readlink -f /proc/",(string .z.i),"/exe"

writelines:{[path;lines] (hsym `$path) 0: lines; }

/ the kdbx-modules checkout: the working directory
REPO:system "cd"

/ f[] with env var e set to v, then e restored; f's error is re-signalled after the restore
withenv:{[e;v;f] o:getenv e; setenv[e;v]; r:@[{(1b;x[])};f;{(0b;x)}]; setenv[e;o]; $[r 0;r 1;'r 1]}

setupfixture:{[]
  system "rm -rf ",APPBASE;
  system "mkdir -p ",APPBASE,"/settings ",APPBASE,"/code/processes ",APPBASE,"/code/common ",APPBASE,"/code/",string[TESTPROCNAME]," ",APPBASE,"/code/testinst ",HDBDIR;
  setenv[`TORQXAPPCONFIG;APPBASE];
  setenv[`TORQXAPPHOME;APPBASE];

  / app-code cascade markers: a file in each tier dir sets a root flag when loaded
  / common app code also overrides one stock check, which must survive init
  writelines[APPBASE,"/code/common/appcommon.q";("APPCOMMON_LOADED:1b";".checks.memorycheck:{[x] `appoverride}")];
  writelines[APPBASE,"/code/",string[TESTPROCNAME],"/appproc.q";enlist "APPPROC_LOADED:1b"];
  writelines[APPBASE,"/code/testinst/appname.q";enlist "APPNAME_LOADED:1b"];
  / -parentproctype fixtures: a parent settings tier (a parent-only key, a key the proctype also sets, and loadprocesscode
  / declared so -loadprocesscode can override it) and parent code recording whether the proctype's code had loaded yet
  writelines[APPBASE,"/settings/pptparent.q";("pptonly:1";"widget:0";"loadprocesscode:1b")];
  system "mkdir -p ",APPBASE,"/code/pptparent";
  writelines[APPBASE,"/code/pptparent/pptcode.q";("PPTCODE:1b";"PPTBEFOREPROC:@[value;`APPPROC_LOADED;0b]")];

  / a scratch hdb: just a serialized table, the simplest thing \l can load
  (hsym `$HDBDIR,"/widgets") set ([]id:1 2 3);

  / query logging off, so the init tests leave it unwired for the querylog tests
  writelines[APPBASE,"/settings/default.q";("owner:`k4unittest";"querylog:(enlist`enabled)!enlist 0b")];
  writelines[APPBASE,"/settings/hdb.q";enlist "dir:`:",HDBDIR];
  writelines[APPBASE,"/settings/",string[TESTPROCNAME],".q";enlist "widget:1"];

  setenv[`K4TORQBASEPORT;"28500"];
  writelines[APPBASE,"/process.csv";
    ("host,port,proctype,procname";
     "localhost,{K4TORQBASEPORT}+80,hdb,hdb";
     "localhost,0,",(string TESTPROCNAME),",testinst")];

  / a custom process type that records its init args and counts calls to its run hook
  writelines[TESTPROCFILE;
    ("\\d .",string TESTPROCNAME;
     "runcalled:0;";
     "deferredcalled:0;";
     "deferred:{[x] deferredcalled::deferredcalled+1};";
     "init:{[config;deps]";
     "  .proc.addinitlist(`.k4unittestproc.deferred;`);";
     "  capturedconfig::config;";
     "  captureddeps::deps;";
     "  deps[`log][`info][`",(string TESTPROCNAME),";\"custom proctype initialised\"];";
     "  };";
     "run:{[] runcalled::runcalled+1};";
     "\\d .")];

  / a launcher that starts a real process through torqx_init.q and writes the timerms its config carried
  writelines[APPBASE,"/launch.q";
    ("system \"l ",REPO,"/di/torq/bin/torqx_init.q\";";
     "(hsym`$getenv[`TORQXAPPHOME],\"/timerms.txt\") 0: enlist .Q.s1 .k4unittestproc.capturedconfig`timerms;";
     "exit 0")];
  }

/ a launcher that starts a real process through torqx_init.q and writes what -parentproctype changed
pptlauncher:{[] writelines[APPBASE,"/launchppt.q";
  ("system \"l ",REPO,"/di/torq/bin/torqx_init.q\";";
   "c:.k4unittestproc.capturedconfig;";
   "(hsym`$getenv[`TORQXAPPHOME],\"/ppt.txt\") 0: enlist .Q.s1 (c`parentproctype;$[`pptonly in key c;c`pptonly;0N];c`widget;@[value;`PPTCODE;0b];@[value;`PPTBEFOREPROC;0N]);";
   "exit 0")]}

/ launch a real process with extra q flags; return (parentproctype;pptonly;widget;parent code loaded;proctype code loaded before it)
launchppt:{[flags]
  pptlauncher[]; f:APPBASE,"/ppt.txt"; system "rm -f ",f;
  system QBIN," ",APPBASE,"/launchppt.q -proctype ",(string TESTPROCNAME)," -procname testinst",flags," -q </dev/null >",APPBASE,"/ppt.log 2>&1";
  value first read0 hsym`$f}

/ launch a real process through torqx_init.q with extra q flags; return the timerms in its config
launchtimerms:{[flags]
  f:APPBASE,"/timerms.txt"; system "rm -f ",f;
  system QBIN," ",APPBASE,"/launch.q -proctype ",(string TESTPROCNAME)," -procname testinst",flags," -q </dev/null >",APPBASE,"/launch.log 2>&1";
  value first read0 hsym`$f}

/ writes a custom proctype whose init errors on its third line
writebroken:{[] writelines[APPBASE,"/code/processes/brokenproc.q";("\\d .brokenproc";"init:{[config;deps]";"  1+`a;";"  };";"\\d .")]; }

launchbroken:{[mode;flags]
  / runs the launcher on the broken proctype with stdin from /dev/null; returns (exit code;output lines)
  / mode `script runs torqx_init.q as q file.q, `qinit loads it through QINIT
  writebroken[];
  logfile:APPBASE,"/broken.log";
  initfile:REPO,"/di/torq/bin/torqx_init.q";
  cmd:(`script`qinit!(QBIN," ",initfile;"QINIT=",initfile," ",QBIN))[mode];
  args:" -proctype brokenproc -procname testinst",flags," -q </dev/null >",logfile," 2>&1; echo $?";
  code:"J"$first system cmd,args;
  :(code;read0 hsym`$logfile);
  }

/ writes loadnamecode into the procname settings tier
enablenamecode:{[] writelines[APPBASE,"/settings/testinst.q";enlist "loadnamecode:1b"]; }

/ a .Q.opt-shape command line with reserved flags (proctype/procname/torqxstackid/p/norun/stoponerror) and two settings (myrows/myname)
sampleopts:{[] `proctype`procname`torqxstackid`p`norun`stoponerror`myrows`myname!((enlist"hdb");(enlist"hdb");(enlist"s1");(enlist"5560");();();(enlist"7");(enlist"widget"))}

/ query-logging helpers: completed rows for one .z.* event, total rows, and one sync and one async message
qlcompleted:{[zc] count select from ((use`di.querylog)`getusage)[] where zcmd=zc,status="c"}
qlrowcount:{[] count ((use`di.querylog)`getusage)[]}
qlsync:{[] .z.pg "1+1"}
qlasync:{[] .z.ps (`upd;`trade;())}
qlcfg:{[on] `procname`querylog!(`qltest;`enabled`flushtime!(on;86400))}
qldiskfile:{[] 0<count key[hsym`$APPBASE,"/logs"] where key[hsym`$APPBASE,"/logs"] like "querylog_qltest_*"}
/ the framework's cascaded querylog section for a proctype, and its rdb settings after command-line overrides
qlsection:{[pt] ((use`di.torq.config)[`cascade][first .m.di.0torq.roots[];"";`;pt;`$string[pt],"1"])`querylog}
qloverride:{[p] (use`di.torq.config)[`overrideconfig][(use`di.torq.config)[`cascade][first .m.di.0torq.roots[];"";`;`rdb;`rdb1];p]}

/ password files under APPBASE/passwords, one per name in d; the previous set is removed first
setpasswords:{[d]
  system "rm -rf ",APPBASE,"/passwords";
  system "mkdir -p ",APPBASE,"/passwords";
  {writelines[APPBASE,"/passwords/",string[x],".txt";enlist y]}'[key d;value d];
  }

teardownfixture:{[]
  system "rm -rf ",APPBASE;
  system "rm -f ",TESTPROCFILE;
  }

/ startupdeps: run waitforstartupdeps with .servers.startupdepcycles mocked; returns the args it got, () if not called
sdrun:{[enabled;cfg]
  o:(@[value;`.servers.enabled;0b];@[value;`.servers.startupdepcycles;::]);
  `.servers.enabled set enabled;
  `.servers.startupdepcycles set {[d;s;c] `SDCALL set (d;s;c)};
  `SDCALL set ();
  .m.di.0torq.waitforstartupdeps[`info`warn`error!3#enlist {[c;m]};cfg];
  `.servers.enabled set o 0;
  `.servers.startupdepcycles set o 1;
  SDCALL
  }
sdtoml:{[] (`rdb`idb;2;5)~sdrun[1b;`startupdeps`startupdepsleep`startupdepcycles!("rdb idb";"2";"5")]}

/ a wait that runs out of cycles signals, failing init
sdfail:{[]
  o:(@[value;`.servers.enabled;0b];@[value;`.servers.startupdepcycles;::]);
  `.servers.enabled set 1b;
  `.servers.startupdepcycles set {[d;s;c] '"cannot connect"};
  r:@[.m.di.0torq.waitforstartupdeps[`info`warn`error!3#enlist {[c;m]}];enlist[`startupdeps]!enlist`rdb;{x}];
  `.servers.enabled set o 0;
  `.servers.startupdepcycles set o 1;
  r~"cannot connect"
  }


/ load the framework permission rules into di.permissions with a systemuser k4usys
systemsetup:{[]
  p:use`di.permissions;
  p[`init][(enlist`enabled)!enlist 1b;`log`handlers!(`info`warn`error!3#{[c;m]};`register`remove`list!({[e;ph;n;p;f]};{[e;n]};{[e]()}))];
  system "l ",REPO,"/di/torq/permissions/default.q";
  p[`adduser][`k4usys;`local;`md5;md5"pw"];
  p[`assignrole][`k4usys;`systemuser];
  }

/ check a systemuser's list-form message
systemallowed:{[msg] (use`di.permissions)[`allowed][`k4usys;msg]}
