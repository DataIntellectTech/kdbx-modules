/ di.subcut - close subscribers whose outbound queue stays over a size limit

cfg:use`di.util.cfg;

/ handle -> consecutive checks over subcutmaxsize
state:(`int$())!`long$();

/ set once the timer job is added, so a second init cannot add it again
registered:0b;

init:{[config;deps]
  / validate deps and settings, then schedule the check if subcutenabled
  if[99h<>type deps;'"di.subcut: deps must be a dict with `log`timer keys"];
  if[not `log in key deps;'"di.subcut: log dependency is required; pass `info`warn`error functions - see di.util.log"];
  if[not `timer in key deps;'"di.subcut: timer dependency is required; pass the di.timer dict - see di.timer"];
  req:`subcutenabled`subcutmaxsize`subcutbreachlimit`subcutcheckfreq;
  if[count m:req except key config;'"di.subcut: missing settings: ",", " sv string m];
  .z.m.log:deps`log;
  .z.m.maxsize:cfg[`aslong] config`subcutmaxsize;
  .z.m.breachlimit:cfg[`aslong] config`subcutbreachlimit;
  if[not cfg[`asbool] config`subcutenabled;:.z.m.log[`info][`subcut;"subscriber cutoff disabled"]];
  if[registered;:.z.m.log[`info][`subcut;"timer job already added"]];
  freq:cfg[`astimespan][`second;config`subcutcheckfreq];
  .z.m.log[`info][`subcut;"adding timer function to periodically check subscriber queue sizes every ",string freq];
  (deps[`timer]`addjob)[`subcut;checksubs;();freq;1h;(enlist`description)!enlist"run subscribercutoff"];
  .z.m.registered:1b;
  };

/ new breach counts: handles over maxsize go up by one, every other handle drops out
breaches:{[current;sizes;maxsize] k!1+0^current k:where sizes>maxsize};

checksubs:{[x]
  / timer job: update breach counts from the queue sizes, then close any handle at the breach limit
  .z.m.state:breaches[state;sum each .z.W;maxsize];
  cutoff each where state>=breachlimit;
  };

cutoff:{[h]
  / close handle h, then run the .z.pc handlers kdb-x does not raise for a deliberate close
  .z.m.log[`info][`subcut;"Cutting off subscriber on handle ",string[h]," due to large buffer size at ",string[sum .z.W h]," bytes"];
  @[hclose;h;{[h;e] .z.m.log[`error][`subcut;"Failed to close handle ",string[h],": ",e]}[h]];
  raisepc h;
  .z.m.state:h _ state;
  };

raisepc:{[h]
  / run the process's .z.pc for h, which kdb-x does not raise for a deliberate hclose, as TorQ's .z.pc[h]; under
  / di.torq.handlers .z.pc is its dispatcher, so every registered observer runs
  if[()~key`.z.pc;:()];
  @[.z.pc;h;{[h;e] .z.m.log[`error][`subcut;"close handlers failed for handle ",string[h],": ",e]}[h]];
  };

/ current breach counts, for inspection
getstate:{[] state};
