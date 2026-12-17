/ mock dependencies and fixture helpers for test.csv, loaded from the repo root; init runs once per process

FIXDIR:"/tmp/di_html_k4unit_fixture";

/ a private module function or variable, for white-box tests
mpriv:{[f] get ` sv `.m.di.0html,f};
setpriv:{[f;v] (` sv `.m.di.0html,f) set v;};
/ f signals an error matching pat, not some other error
errlike:{[f;pat] @[{x[];0b};f;{[p;e] e like p}pat]};

/ capturing logger
calls:([]lvl:`symbol$();ctx:`symbol$();msg:());
mocklogfn:{[lvl;ctx;msg] `calls insert (lvl;ctx;msg);};
logged:{[l;pat] 0<count select from calls where lvl=l,msg like pat};
mocklog:{[] `info`warn`error!(mocklogfn[`info;;];mocklogfn[`warn;;];mocklogfn[`error;;])};

/ mock handlers: records each registration
handlers:([]event:`symbol$();phase:`symbol$();nm:`symbol$();func:());
mockregister:{[e;ph;nm;pri;f] `handlers insert (e;ph;nm;f);};
/ list shows OWNER as the exec owner of .z.ws when set
OWNER:`;
mocklist:{[e] $[null OWNER;([]phase:`symbol$();name:`symbol$();priority:`long$());([]phase:enlist`exec;name:OWNER;priority:0j)]};
mockdeps:{[] `log`handlers!(mocklog[];`register`remove`list!(mockregister;{[x;y]};mocklist))};

/ a page with the placeholders readpagereplaceHP fills
writepage:{[] system "mkdir -p ",FIXDIR; (hsym `$FIXDIR,"/page.html") 0: enlist "KDBCONNECT.init(MYKDBSERVER,MYKDBPORT);";};

/ messages a modifier would send, captured instead
SENT:();
capture:{[x] `SENT set SENT,enlist x; ""};

/ tables to publish
trade:([]time:2026.12.14D10:00:00 2026.12.14D10:00:01;sym:`a`b;price:1 2f);
keyedt:([sym:`a`b]price:1 2f);
