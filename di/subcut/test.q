/ test helpers: mock deps, a capturing logger and a peer q process to act as a slow subscriber

FIXDIR:"/tmp/disubcuttest";
QBIN:first system "readlink -f /proc/",(string .z.i),"/exe";
isfree:{[p] not @[{hclose hopen x;1b};(`$":localhost:",string p;100);0b]};
waitlisten:{[p] d:.z.p+0D00:00:05; while[(.z.p<d) and isfree p; system "sleep 0.05"]; not isfree p};

/ capturing logger
caplog:([]lvl:`symbol$();ctx:`symbol$();msg:());
capdep:`info`warn`error!({[c;m] `caplog insert (`info;c;m)};{[c;m] `caplog insert (`warn;c;m)};{[c;m] `caplog insert (`error;c;m)});
logged:{[s] any caplog[`msg] like s};

/ mock timer: records addjob calls without scheduling
jobs:([]id:`symbol$();period:`timespan$();mode:`short$());
mocktimer:enlist[`addjob]!enlist {[id;func;params;period;mode;opts] `jobs insert (id;period;`short$mode);};

/ test .z.pc: records each handle it is run for
fired:`int$();
recordpc:{[w] `fired set fired,w;};

/ settings with overrides
settings:{[o] (`subcutenabled`subcutmaxsize`subcutbreachlimit`subcutcheckfreq!(1b;100000000;3;60)),o};
mockdeps:{[] `log`timer!(capdep;mocktimer)};

/ the module's private namespace, for calling its internals directly
priv:{[] .m.di.0subcut};

/ start a plain q peer on a free port; returns the port
startpeer:{[]
  system "mkdir -p ",FIXDIR;
  p:first p where isfree each p:45000+(`int$.z.i mod 10000)+til 200;
  system QBIN," -p ",string[p]," -q </dev/null >",FIXDIR,"/peer",string[p],".log 2>&1 &";
  if[not waitlisten p;'"test: peer failed to listen"];
  p
  };

/ make handle h a slow subscriber: block the peer, then queue n random bytes to it
makeslow:{[h;n] neg[h]"system \"sleep 3\""; neg[h] ({[x]};n?0xff); };

/ stop the peer on port p
stoppeer:{[p] @[{h:hopen x; neg[h]"exit 0"; neg[h][]};`$":localhost:",string p;{}]; };
