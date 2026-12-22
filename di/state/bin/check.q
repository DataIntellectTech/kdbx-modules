/ check that loading a module leaves nothing behind but its own namespace and the name it is loaded into
/   q bin/check.q                          every module beside this one (kdbx-modules/di/*)
/   q bin/check.q -dir path/to/di          every module in another directory
/   q bin/check.q -mod qsp os              only these
/ each module is loaded in a fresh q, between two captures. Anything the load changed outside .m is
/ listed - globals, other modules' settings, .z handlers, system settings such as \t or \cd. Only
/ the load is checked: a module's init is not called. Exits 1 if any module changed something or
/ would not load

o:.Q.opt .z.x;
iswin:.z.o like"w*";
sep:$[iswin;";";":"];

/ normalise path separators to /
norm:{[p] :ssr[p;"\\";"/"];};

/ shell-quote a string safely for POSIX sh or Windows cmd
shq:{[s] :$[iswin;"\"",ssr[s;"\"";"\\\""],"\"";"'",ssr[s;"'";"'\\''"],"'"];};

/ an absolute path for path p
absolute:{[p]
  p:norm p;
  if["/"=first p;:p];
  if[iswin&(count[p]>1)&":"=p 1;:p];
  :norm[system"cd"],"/",p;
  };

/ the directory holding path p, with a trailing /
dirof:{[p] :$[count i:where p="/";(1+last i)#p;"./"];};

/ the directory above directory d (which ends in /)
parent:{[d] :dirof -1_d;};

/ this script's directory
here:dirof absolute string .z.f;

/ ------------------------------------------------------------------ one module, in its own q

/ load module m into the global mod, or give the error
load1:{[m] `mod set use m;:"";};

/ an error as a value
errorof:{[e] :e;};

one:{[m;out]
  / load module m between two captures, and save (error;changes) to out
  s:use`di.state;
  / check the built-ins too: a module that redefines something in .q or .Q is leaking
  s[`unignore]`.q`.Q`.h`.j`.o;
  s[`ignore]`.m`.Q.m.M;
  s[`setstate]`before;
  r:@[load1;m;errorof];
  s[`setstate]`after;
  rpt:select ns,name,kind,change,detail from s[`explain]s[`collapse]s[`comparestate][`before;`after]where name<>`mod;
  (hsym`$out)set(r;rpt);
  };

if[`one in key o;one[`$first o`one;first o`out];exit 0];

/ wide enough to show the detail column of a report (only here: the child q must keep its defaults)
system"c 50 200";

/ ------------------------------------------------------------------ every module

/ where the modules are, and their org: di for kdbx-modules/di
dir:absolute$[`dir in key o;first o`dir;parent parent here];
dir:$["/"=last dir;-1_dir;dir];
org:last"/"vs dir;

/ QPATH for the child q: caller's QPATH first (if set), then the modules being checked, then this one
curqpath:getenv`QPATH;
qpath:sep sv($[count curqpath;enlist curqpath;()],(dirof dir;parent parent parent here));

/ is m a module? (a directory with an init.q)
ismodule:{[m] :`init.q in key hsym`$dir,"/",string m;};

mods:$[`mod in key o;`$o`mod;m where ismodule each m:key hsym`$dir];

tmpbase:{[]
  t:getenv$[iswin;`TEMP;`TMPDIR];
  if[0=count t;t:$[iswin;norm system"cd";"/tmp"]];
  t:norm t;
  :$["/"=last t;-1_t;t];
  }[];

tmp:tmpbase,"/statecheck",string .z.i;
$[iswin;system"mkdir ",shq ssr[tmp;"/";"\\"];system"mkdir -p ",shq tmp];

check:{[m]
  / load module m in a fresh q: (module;error;changes)
  out:tmp,"/",string m;
  name:org,".",string m;
  cmd:$[iswin;
    "set \"QPATH=",qpath,"\" && q ",shq[here,"check.q"]," -one ",name," -out ",shq[out]," <NUL >",shq[out,".log"]," 2>&1 & echo %ERRORLEVEL%";
    "(QPATH=",shq[qpath]," q ",shq[here,"check.q"]," -one ",shq[name]," -out ",shq[out]," </dev/null >",shq[out,".log"]," 2>&1); echo $?"];
  system cmd;
  if[()~key hsym`$out;
    lg:@[read0;hsym`$out,".log";enlist"no log output"];
    err:$[count lg;" / "sv(-3#lg)except enlist"";"empty log"];
    :(m;"did not finish: ",err;())];
  r:get hsym`$out;
  :(m;r 0;r 1);
  };

/ did module result r fail to load, or change something?
failed:{[r] :0<count r 1;};
dirty:{[r] :0<count r 2;};

/ one line for module result r
summarise:{[r] -1(15$string r 0),"   ",$[failed r;"did not load: ",r 1;dirty r;string[count r 2]," change(s)";"clean"];};

/ what module result r changed
detail:{[r] -1"\n== ",string r 0;show r 2;};

res:check each mods;
$[iswin;@[system;"rmdir /s /q ",shq ssr[tmp;"/";"\\"];{}];@[system;"rm -rf ",shq tmp;{}]];
-1"module            result";
summarise each res;
detail each res where dirty each res;
exit`int$any(failed each res)|dirty each res;
