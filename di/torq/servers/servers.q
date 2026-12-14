/ connection management; registry, config and protocol functions at root .servers.*

/ --- module-local state (initial values at load; read/written via .z.m at runtime) ---

/ shared config helpers - see di.util.cfg
cfg:use`di.util.cfg;
named:cfg`named;
astimespan:cfg`astimespan;

self:`proctype`procname!``;

/ whether init has registered the .z.pc observer and timer jobs
registered:0b;

/ flat config key -> (.servers global;default)
settings:(`enabled`connections`discoveryregister`connectionsfromdiscovery`subscribetodiscovery`discoveryretry`tracknontorqprocess`hopentimeout,
  `retry`retain`autoclean`debug`startup`discovery`userpass`passwords`sockettype)!(
  (`.servers.enabled;1b);
  (`.servers.CONNECTIONS;`);
  (`.servers.DISCOVERYREGISTER;1b);
  (`.servers.CONNECTIONSFROMDISCOVERY;1b);
  (`.servers.SUBSCRIBETODISCOVERY;1b);
  (`.servers.DISCOVERYRETRY;0D00:05);
  (`.servers.TRACKNONTORQPROCESS;0b);
  (`.servers.HOPENTIMEOUT;2000);
  (`.servers.RETRY;0D00:05);
  (`.servers.RETAIN;`long$0D00:30);
  (`.servers.AUTOCLEAN;0b);
  (`.servers.DEBUG;1b);
  (`.servers.STARTUP;0b);
  (`.servers.DISCOVERY;enlist`);
  / credentials for OUTBOUND connections, appended by opencon. A process that permissions its
  / own handlers (see di.permissions) refuses an unauthenticated peer, so without these the
  / stack cannot talk to itself. `userpass` is `user:pass` for every target; `passwords` is a
  / per-target override keyed on hpup. di.torq resolves userpass from a credentials file -
  / see its passwordfile cascade.
  (`.servers.USERPASS;`);
  (`.servers.PASSWORDS;enlist[`]!enlist `);
  / proctype -> `tcp, `tcps or `unix for connections to it; unlisted proctypes use tcp
  (`.servers.SOCKETTYPE;(`symbol$())!`symbol$()));

socktypes:{[d]
  / internal - proctype!sockettype as symbols (TOML gives strings); an unknown type signals
  if[99h<>type d;'"must be a dict of proctype -> tcp, tcps or unix"];
  v:$[11h=type v:value d;v;`$v];
  if[count b:v except `tcp`tcps`unix;'"unknown socket type: ",", " sv string b];
  (key d)!v
  };

raiseerror:{[ctx;msg]
  / internal - log an error under ctx then signal it
  .z.m.logerr[ctx;msg];
  '"di.torq.servers: ",string[ctx],": ",msg;
  };

init:{[deps]
  / wire deps and config, publish root names, register .z.pc and retry timers once
  if[99h<>type deps;
    '"di.torq.servers: deps must be a dict of injectables + config"];
  if[not all `log`timer`handlers in key deps;
    '"di.torq.servers: log, timer and handlers dependencies are required (see di.util.log, di.timer, di.torq.handlers)"];
  if[99h<>type deps`log;
    '"di.torq.servers: log value must be a dict; pass `info`warn`error functions"];
  if[not all (`info`warn`error) in key deps`log;
    '"di.torq.servers: log dict must have `info`warn`error keys; got: ",(", " sv string key deps`log)];
  if[99h<>type deps`timer;
    '"di.torq.servers: timer value must be a dict (see di.timer)"];
  if[99h<>type deps`handlers;
    '"di.torq.servers: handlers value must be a dict (see di.torq.handlers)"];
  if[not all `proctype`procname in key deps;
    '"di.torq.servers: proctype and procname (self-identity) are required in deps"];
  if[not all -11h=type each deps`proctype`procname;
    '"di.torq.servers: proctype and procname must be symbols"];
  .z.m.loginfo:deps[`log]`info;
  .z.m.logwarn:deps[`log]`warn;
  .z.m.logerr:deps[`log]`error;
  .z.m.timer:deps`timer;
  .z.m.handlers:deps`handlers;
  .z.m.self:`proctype`procname!deps`proctype`procname;
  .z.m.processcsv:$[`processcsv in key deps;deps`processcsv;""];
  / registry
  @[value;`.servers.SERVERS;{set[`.servers.SERVERS;([]procname:`symbol$();proctype:`symbol$();hpup:`symbol$();w:`int$();hits:`int$();startp:`timestamp$();lastp:`timestamp$();endp:`timestamp$();attributes:())]}];
  / config
  {[deps;k] set[first .z.m.settings k;$[k in key deps;deps k;last .z.m.settings k]]}[deps] each key .z.m.settings;
  .servers.RETRY:named[`retry;astimespan[`second];.servers.RETRY];
  .servers.DISCOVERYRETRY:named[`discoveryretry;astimespan[`second];.servers.DISCOVERYRETRY];
  .servers.SOCKETTYPE:named[`sockettype;socktypes;.servers.SOCKETTYPE];
  / a string or a list of strings (TOML has no symbol type)
  .servers.CONNECTIONS:$[11h=abs type c:.servers.CONNECTIONS;c;`$c];
  set[`.servers.NONTORQPROCESSFILE;$[`nontorqprocessfile in key deps;hsym deps`nontorqprocessfile;hsym `$("/" sv -1_"/" vs .z.m.processcsv),"/nontorqprocess.csv"]];
  / live-handle checks
  set[`.dotz.liveh;{x in key .z.W}];
  set[`.dotz.livehn;{x in 0Ni,key .z.W}];
  set[`.dotz.liveh0;{x in 0i,key .z.W}];
  pub:`opencon`cleanup`addnthawc`getdetails`addhw`addw`addh`retry`retrydiscovery`autodiscovery`retryrows`removerows`register`querydiscovery`registerfromdiscovery`addprocs`procupdate`refreshattributes`getserverbytype`gethandlebytype`gethpbytype`domainsocketsenabled`formathp`formatprocs`startup`pc!(opencon;cleanup;addnthawc;getdetails;addhw;addw;addh;retry;retrydiscovery;autodiscovery;retryrows;removerows;register;querydiscovery;registerfromdiscovery;addprocs;procupdate;refreshattributes;getserverbytype;getserverbytype[;`w;];gethpbytype;domainsocketsenabled;formathp;formatprocs;startup;pc);
  / root .servers.gethandlebytype is getserverbytype[;`w;], reopening dead handles
  set'[` sv/:`.servers,/:key pub;value pub];
  if[not .z.m.registered;
    / .z.pc
    (.z.m.handlers[`register])[`.z.pc;`;`servers;0j;pc];
    / retry timers
    if[.servers.enabled;
      if[.servers.DISCOVERYRETRY>0;(.z.m.timer[`addjob])[`discoveryretry;retrydiscovery;();.servers.DISCOVERYRETRY;3;()!()]];
      if[.servers.RETRY>0;(.z.m.timer[`addjob])[`serversretry;retry;();.servers.RETRY;3;()!()]]];
    .z.m.registered:1b;
    ];
  .z.m.loginfo[`init;"di.torq.servers initialised"];
  };

/ open a connection
/ attach outbound credentials, as TorQ's opencon does. A per-target PASSWORDS entry wins over
/ USERPASS; a hpup that already carries credentials is left alone, which is how the colon count
/ is used - ":host:port" has two, ":tcps://host:port" three.
withcreds:{[hpup]
  s:string hpup;
  tcps:s like ":tcps:*";
  up:.servers.USERPASS^.servers.PASSWORDS hpup;
  $[null up;hpup;(2+tcps)>=sum ":"=s;`$s,":",string up;hpup]
  };

opencon:{[hpup]
  if[.servers.DEBUG;.z.m.loginfo[`conn;"attempting to open handle to ",string hpup]];
  / the credentialed string is never logged - it carries a plaintext password
  r:@[{(hopen (x;.servers.HOPENTIMEOUT);"")};withcreds hpup;{(0Ni;x)}];
  if[.servers.DEBUG;.z.m.loginfo[`conn;"connection to ",(string hpup),$[null first r;" failed: ",last r;" successful"]]];
  if[null first r;.z.m.logwarn[`servers;"failed to open connection to ",(string hpup),": ",last r]];
  first r
  };

readprocesscsv:{[path]
  / read the process.csv (host,port,proctype,procname) at the given path
  fsym:`$":",path;
  if[0=count key fsym;raiseerror[`readprocesscsv;"process.csv not found at ",path]];
  t:("S*SS";enlist",") 0: fsym;
  t[`port]:"i"$portvalue each t`port;
  t
  };

/ internal - a port as TorQ reads it: {VAR} expands from the environment and the result is evaluated, e.g. {KDBBASEPORT}+20; null unless one int
portvalue:{[p] @[{r:"I"$string value expandenv x;$[-6h=type r;r;0Ni]};p;0Ni]};

/ internal - expand {VAR} placeholders; an unset variable signals, an unmatched { is kept
expandenv:{[s] c:"{" vs s; first[c],raze {i:x?"}";$[i=count x;"{",x;$[count e:getenv`$i#x;e;'"unset ",i#x],(i+1)_x]} each 1_c};

cleanup:{if[count w0:exec w from`.servers.SERVERS where not .dotz.livehn w;
    update endp:.z.p,lastp:.z.p,w:0Ni from`.servers.SERVERS where w in w0];
  if[.servers.AUTOCLEAN;delete from`.servers.SERVERS where not .dotz.liveh w,(.z.p^endp)<.z.p-.servers.RETAIN];}

/ add a new server for current session
addnthawc:{[name;proctype;hpup;attributes;W;checkhandle]
  if[checkhandle and not isalive:.dotz.liveh W;'"invalid handle"];
  cleanup[];
  $[not hpup in (exec hpup from .servers.SERVERS) inter (exec hpup from .servers.nontorqprocesstab);
    `.servers.SERVERS insert(name;proctype;lower hpup;W;0i;$[isalive;.z.p;0Np];.z.p;0Np;attributes);
    .z.m.loginfo[`conn;"Removed double entries: name->", string[name],", proctype->",string[proctype],", hpup->\"",string[hpup],"\""]];
  W
  }

/ return the details of the current process
getdetails:{(.z.f;.z.h;system"p";.z.m.self`procname;.z.m.self`proctype;@[value;(`.proc.getattributes;`);()!()])}

/ add session behind a handle
addhw:{[hpuP;W]
  info:`f`h`port`procname`proctype`attributes!(@[W;({$[`getdetails in key`.servers;.servers.getdetails[];(.z.f;.z.h;system"p";`;`;$[`getattributes in key`.proc;.proc.getattributes[];()!()])]};`);(`;`;0Ni;`;`;()!())]);
  if[0Ni~info`port;'"remote call failed on handle ",string W];
  if[null name:info`procname;name:`$last("/"vs string info`f)except enlist""];
  if[0=count name;name:`default];
  / tcp, not SOCKETTYPE: discovery serves this hpup and addprocs re-reads host and port from it
  if[null hpuP;hpuP:formathp[info`h;info`port;`tcp;info`proctype;info`procname]];
  delete from `.servers.SERVERS where w=W;
  addnthawc[name;info`proctype;hpuP;info`attributes;W;0b]}

addw:addhw[`]

/ open a connection to a server and store its details
addh:{[hpuP]
  W:opencon hpuP;
  $[null W;
    '"failed to open handle to ",string hpuP;
    addhw[hpuP;W]]}

/ after getting new servers run retry to open connections
retry:{retryrows exec i from `.servers.SERVERS where not .dotz.liveh0 w,not proctype=`discovery}

retrydiscovery:{
  if[count d:exec i from `.servers.SERVERS where proctype=`discovery,not ({any .dotz.liveh0 x};w) fby hpup, i=(first;i) fby hpup;
    .z.m.loginfo[`conn;"attempting to connect to discovery services"];
    retryrows d;
    if[.servers.DISCOVERYREGISTER and count h:exec w from .servers.SERVERS[d] where .dotz.liveh w;
      .z.m.loginfo[`conn;"registering with discovery services"];
      @[;(`..register;`);()] each neg h];
    if[.servers.CONNECTIONSFROMDISCOVERY and count h;
      registerfromdiscovery[$[`discovery in .servers.CONNECTIONS;(.servers.CONNECTIONS,()) except `discovery;.servers.CONNECTIONS];0b]];
    ]}

/ Called by the discovery service when it restarts
autodiscovery:{if[.servers.DISCOVERYRETRY>0; .servers.retrydiscovery[]]}

/ Attempt to make a connection for specified row ids
retryrows:{[rows]
  a:{$[not null x;@[x;({.proc.getattributes[]};::);()!()];()!()]};
  handles:opencon each exec hpup from .servers.SERVERS where i in rows;
  update lastp:.z.p,w:handles from`.servers.SERVERS where i in rows;
  update attributes:a each w,startp:?[null w;0Np;.z.p] from`.servers.SERVERS where i in rows;
  if[count connectedrows:select from`.servers.SERVERS where i in rows,.dotz.liveh0 w;
    .servers.connectcustom[connectedrows]]}

/ close handles and remove rows from the table
removerows:{[rows]
  @[hclose;;()] each .servers.SERVERS[rows][`w] except 0 0Ni;
  @[.z.pc;;()] each .servers.SERVERS[rows][`w] except 0 0Ni;
  delete from `.servers.SERVERS where i in rows}

/ Create some connections and optionally connect to them
register:{[connectiontab;proc;connect]
  / this process's own row is skipped - process.csv and discovery both list it, and dialling it only times out
  connectiontab:select from connectiontab where not (proctype=.z.m.self`proctype)&procname=.z.m.self`procname;
  {addnthawc[x`procname;x`proctype;x`hpup;()!();0Ni;0b]}each distinct select from connectiontab where proctype=proc;
  if[connect;
    $[`discovery=proc;retrydiscovery[];retry[]]]};

/ services from the live discovery services
querydiscovery:{[procs]
  if[0=count procs;:()];
  .z.m.loginfo[`conn;"querying discovery services for processes of types "," " sv string procs,()];
  h:exec w from .servers.getservers[`proctype;`discovery;()!();0b;0b];
  $[0=count h;
    [.z.m.loginfo[`conn;"no discovery services available"];()];
    raze @[;(`getservices;procs;.servers.SUBSCRIBETODISCOVERY);()] each h]}

/ register processes from the discovery service
registerfromdiscovery:{[procs;connect]
  if[`discovery in procs; '"cannot use registerfromdiscovery to locate discovery services"];
  .z.m.loginfo[`conn;"requesting processes from discovery service"];
  res:querydiscovery[procs];
  if[0=count res; .z.m.loginfo[`conn;"no processes found"]; :()];
  addprocs[res;procs;connect];}

addprocs:{[connectiontab;procs;connect]
  connectiontab:formatprocs[delete split from update host:hpup^`$last each -1 _' split, port:"I"$last each split from update split:{":" vs string x}each hpup from connectiontab];
  res:select from connectiontab where not ([]procname;proctype;hpup) in select procname,proctype,hpup from .servers.SERVERS;
  if[not count[res]=count connectiontab;
    if[`attributes in cols connectiontab;
      .servers.SERVERS:.servers.SERVERS lj 3!select procname,proctype,hpup,attributes from connectiontab where not ([]procname;proctype;hpup) in select procname,proctype,hpup from .servers.SERVERS]];
  removerows exec i from `.servers.SERVERS where hpup in exec hpup from res;
  register[res;;connect] each $[procs~`ALL;exec distinct proctype from res;procs,()];
  .servers.addprocscustom[res;procs]}

/ used to handle updates from the discovery service
procupdate:{[procs] addprocs[procs;exec distinct proctype from procs;0b];}

/ re-register this process's attributes with each discovery service
refreshattributes:{
  retrydiscovery[];
  (neg exec w from .servers.getservers[`proctype;`discovery;()!();0b;0b])@\:(`..register;`);
  }

/ return true if unix domain sockets can be used
domainsocketsenabled:{[]
  notwin:not .z.o like "w*";
  iskdbv:3.4<=.z.K;
  :notwin and iskdbv;
  }

/ format hpup from procs table, take into account ipc type
formathp:{[HOST;PORT;IPCTYPE;PROCTYPE;PROCNAME]
  ipctype:IPCTYPE;
  isunixsocket:ipctype = `unix;
  notsamebox:not any HOST in `localhost,.z.h;
  host:string $[HOST=`localhost;.z.h;HOST];
  port:string PORT;
  if[isunixsocket and notsamebox;
    .z.m.logwarn[`formathp;"Expects to connect via domain sockets, but host is not on the same machine. Reverting IPC mechanism to TCP"];
    ipctype:`tcp;
    ];
  if[isunixsocket and not domainsocketsenabled[];
    .z.m.logwarn[`formathp;"Domain sockets are not enabled for this system. Reverting IPC mechanism from to TCP"];
    ipctype:`tcp;
    ];
  if[ipctype = `tcp;
    hpup:lower `$":",host,":",port;
    ];
  if[ipctype = `tcps;
    hpup:lower `$":tcps://",host,":",port;
    ];
  if[ipctype = `unix;
    hpup:lower `$":unix://",port;
    ];
  :hpup;
  }

/ do full formatting of proc table
formatprocs:{[PROCS]
  procs:update ipctype:`tcp^.servers.SOCKETTYPE proctype from PROCS;
  procs:update hpup:.servers.formathp'[host;port;ipctype;proctype;procname] from procs;
  :procs;
  }

/ called at start up; config`connections and config`processcsv give the connections and process file
startup:{[config]
  if[`connections in key config;
    .servers.CONNECTIONS:$[11h=abs type c:config`connections;c;`$c]];
  pf:$[`processcsv in key config;config`processcsv;.z.m.processcsv];
  .servers.procstab:procs:formatprocs readprocesscsv pf;
  .servers.nontorqprocesstab:formatprocs $[count key .servers.NONTORQPROCESSFILE;readprocesscsv 1_string .servers.NONTORQPROCESSFILE;0#procs];
  if[count .servers.DISCOVERY;
    if[not null first .servers.DISCOVERY;
      if[count select from procs where hpup in .servers.DISCOVERY; .z.m.logerr[`startup; "host:port in .servers.DISCOVERY list is already present in data read from ",pf]];
      procs,:([]host:`;port:0Ni;proctype:`discovery;procname:`;hpup:.servers.DISCOVERY)]];
  connectedprocs:select procname, proctype, hpup from .servers.SERVERS;
  procs:delete from procs where ([] procname; proctype; hpup) in connectedprocs;
  nontorqprocs:delete from .servers.nontorqprocesstab where ([] procname; proctype; hpup) in connectedprocs;
  if[not any count each (procs;nontorqprocs); .z.m.loginfo[`conn;"No new processes to connect to.  Escaping..."];:()];
  if[.servers.CONNECTIONSFROMDISCOVERY or .servers.DISCOVERYREGISTER;
    register[procs;`discovery;0b];
    retrydiscovery[]];
  if[not .servers.CONNECTIONSFROMDISCOVERY; register[procs;;0b] each $[.servers.CONNECTIONS~`ALL;exec distinct proctype from procs;.servers.CONNECTIONS]];
  if[.servers.TRACKNONTORQPROCESS;register[nontorqprocs;;0b] each $[.servers.CONNECTIONS~`ALL;exec distinct proctype from nontorqprocs;.servers.CONNECTIONS]];
  retry[]}

pc:{[W] update w:0Ni,endp:.z.p from`.servers.SERVERS where w=W;cleanup[];}

getservers:{[pt]
  / every live (non-null handle) SERVERS row for a proctype.
  if[not -11h=type pt;raiseerror[`getservers;"proctype must be a symbol"]];
  select from .servers.SERVERS where proctype=pt, not null w
  };

selector:{[tab;selection]
  / internal - pick one row from a live-server table by algorithm.
  $[selection=`roundrobin;first `lastp xasc tab;
    selection=`any;      rand tab;
    selection=`last;     last `lastp xasc tab;
    raiseerror[`selector;"unknown selection type ",string selection]]
  };

updatestats:{[wh]
  / internal - bump hits/lastp on the row whose handle was just handed out.
  .servers.SERVERS:update lastp:.z.p,hits:1+hits from .servers.SERVERS where w=wh
  };

gethandlebytype:{[pt;selection]
  / a live handle for a proctype by selection (`any`roundrobin`last), or 0Ni; bumps usage stats
  if[not -11h=type pt;raiseerror[`gethandlebytype;"proctype must be a symbol"]];
  if[not -11h=type selection;raiseerror[`gethandlebytype;"selection must be a symbol (`any`roundrobin`last)"]];
  r:getservers[pt];
  if[0=count r;:0Ni];
  wh:(selector[r;selection])`w;
  updatestats[wh];
  wh
  };

/ one server value for a proctype from SERVERS, reopening dead handles first
getserverbytype:{[ptype;serverval;selection]
  r:.servers.getservers[`proctype;ptype;()!();1b;1b];
  if[count r;
    r:selector[r;selection];
    updatestats[r`w]];
  r[serverval]}

gethpbytype:getserverbytype[;`hpup;]

signalfound:{[pt]
  / internal - log and return 1b once a connection to pt exists.
  .z.m.loginfo[`servers;"connected to ",string pt];
  1b
  };

waitfortype:{[pt;timeoutms;pollms]
  / poll startup and retry every pollms until pt is live (1b) or timeoutms passes (0b)
  if[not -11h=type pt;raiseerror[`waitfortype;"proctype must be a symbol"]];
  if[not (abs type timeoutms) within 5 7h;raiseerror[`waitfortype;"timeoutms must be an integer (ms)"]];
  if[not (abs type pollms) within 5 7h;raiseerror[`waitfortype;"pollms must be an integer (ms)"]];
  deadline:.z.p+`timespan$1000000*`long$timeoutms;
  .z.m.loginfo[`servers;"waiting up to ",(string timeoutms),"ms for a ",(string pt)," connection"];
  while[(0=count getservers pt) and .z.p<deadline;
    startup ()!();
    retry[];
    if[0<count getservers pt;:signalfound pt];
    system "sleep ",string pollms%1000;
    ];
  $[0<count getservers pt;signalfound pt;
    [.z.m.logwarn[`servers;"timed out after ",(string timeoutms),"ms waiting for a ",(string pt)," connection"];0b]]
  };

getapimeta:{[]
  / this module's api metadata, one row per callable function
  :flip `name`public`descrip`params`return!flip(
    (`startup;         1b; "open connections to the config's proctypes from process.csv (config carries connections + processcsv)"; "[dict: config with `connections + `processcsv]"; "null");
    (`getservers;      1b; "live SERVERS rows for a proctype";                                      "[symbol: proctype]";                              "table: live server rows");
    (`gethandlebytype; 1b; "one live handle for a proctype via any/roundrobin/last selection";      "[symbol: proctype; symbol: selection]";           "int: handle, 0Ni if none");
    (`waitfortype;     1b; "block until a proctype connects or timeout elapses";                    "[symbol: proctype; long: timeoutms; long: pollms]"; "boolean: 1b connected, 0b timed out");
    (`readprocesscsv;  1b; "read process.csv, resolving {VAR} port expressions as TorQ";             "[string: path]";                                  "table: host, port, proctype, procname"));
  };

/ match required attributes against advertised ones
attributematch:{[req;avail]
    vals:key[req] inter key avail;
    notpresent:noval!(count noval:key[req] except key avail)#enlist(0b;());
    notpresent,vals!{($[0>type y;x~y;all x in y];(x,()) inter y,())}'[req vals;avail vals]}

/ root, for .sub: servers matching types or names, optionally reopening closed handles
.servers.getservers:{[nameortype;lookups;req;autoopen;onlyone]
    r:$[`~lookups; select procname,proctype,lastp,w,hpup,attributes,index:i from .servers.SERVERS;
        nameortype~`proctype; select procname,proctype,lastp,w,hpup,attributes,index:i from .servers.SERVERS where proctype in lookups;
        select procname,proctype,lastp,w,hpup,attributes,index:i from .servers.SERVERS where procname in lookups];
    if[0=count r;:update attributematch:attributes from r];
    r:update alive:.dotz.liveh w from r;
    if[autoopen;
        if[(count r) > alivecount:sum r`alive;
            if[(alivecount=0) or (not onlyone) or (any not exec max alive by agg:?[nameortype~`proctype;proctype;procname] from r);
                retryrows exec index from r where not alive;
                r:select procname,proctype,lastp,w,hpup,attributes,alive:.dotz.liveh w from .servers.SERVERS where i in r`index]]];
    select procname,proctype,lastp,w,hpup,attributes,attribmatch:.z.m.attributematch[req]each attributes from r where alive}

/ root, for .sub: run on (re)connected SERVERS rows
.servers.connectcustom:@[value;`.servers.connectcustom;{{[connectedrows]}}];
/ addprocs' hook for bespoke extensions when adding processes
.servers.addprocscustom:@[value;`.servers.addprocscustom;{{[connectiontab;procs]}}];

/ are any required processes not connected
reqprocsnotconn:{[requiredprocs;typeorname]
    not all requiredprocs in ?[`.servers.SERVERS;enlist (`.dotz.liveh;`w);();typeorname]
  };

reqproctypesnotconn:reqprocsnotconn[;`proctype];

reqprocnamesnotconn:reqprocsnotconn[;`procname];

/ block until all required processes are connected
startupdepcyclestypename:{[requiredprocs;typeornamefunc;timeintv;cycles]
  n:1;
  .servers.startup ()!();
  while[typeornamefunc requiredprocs;
    if[n>cycles;
      b:((),requiredprocs)except(),exec proctype from .servers.SERVERS where .dotz.liveh w;
      .z.m.logerr[`connectionreport;s:string[.z.m.self`procname]," cannot connect to ",","sv string'[b]];
      's;
     ];
    system "sleep ",string timeintv;
    n+:1;
    .servers.startup ()!();
   ];
 };

/ root, for chainedtp and segmentedtp
.servers.startupdepnamecycles:startupdepcyclestypename[;reqprocnamesnotconn;;];

/ root: block until all required proctypes are connected, for a number of cycles or forever
.servers.startupdepcycles:startupdepcyclestypename[;reqproctypesnotconn;;];
.servers.startupdependent:startupdepcyclestypename[;reqproctypesnotconn;;0W];
