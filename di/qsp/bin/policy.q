/ check and review a policy kept as files - for CI, and for pull requests
/   q di/qsp/bin/policy.q -dir policy                             check, then who can read what
/   q di/qsp/bin/policy.q -dir new/policy -was old/policy         ...and what the change changes
/   q di/qsp/bin/policy.q -dir p -user alice bob                  only these users
/   q di/qsp/bin/policy.q -dir p -init /path/to/hdb -test         load the data, and run tests.csv
/ the policy's own defs.q is loaded with it (fromfiles)
/   q di/qsp/bin/policy.q -dir p -init /path/to/hdb -measure      measure bytes per row into schema.csv
/ exits 1 if the policy would not load, so a broken policy fails the build. Tables not loaded here
/ are described by the policy's schema.csv, so no data is needed. -init loads q that the policy
/ names: fn: filters, clock functions, functions in functions.csv - or the data itself, if you
/ would rather
/ a tests.csv beside the policy (see suite.q) is always checked, and run with -test: each query as
/ its user against the loaded data, which -init must load. A test that fails fails the build

.Q.m.SP:(enlist {[f] $[count i:where f="/";(1+last i)#f;"./"],"../../../"} string .z.f),.Q.m.SP;
qsp:use`di.qsp;
\c 50 250

o:.Q.opt .z.x;
if[not `dir in key o;-2"usage: q di/qsp/bin/policy.q -dir DIR [-was DIR] [-init FILE ...] [-user U ...] [-test] [-measure]";exit 2];
/ every path absolute before anything loads: loading a database moves the working directory into it
absolute:{[x] :$["/"=first x;x;system["cd"],"/",x];};
@[`o;`dir`was`init inter key o;{absolute each x}];
if[`init in key o;{system"l ",x} each o`init];

/ -measure: schema.csv's bytes measured again from the tables -init loaded, everything else kept -
/ for a nightly job, or after the data changes shape. A column moving by more than a quarter is
/ listed: estimates made from the old figure were that far out
if[`measure in key o;
  ch:qsp.remeasure first o`dir;
  -1"schema.csv in ",(first o`dir),": ",string[count ch]," column size",$[1=count ch;"";"s"]," measured anew";
  big:select from ch where not null was, 0.25<abs[now-was]%was;
  if[count big;-1"moved by more than a quarter:";show big];
  -1""];

/ one problem with a policy, to stderr
showproblem:{[x] -2"  ",string[x`file],$[x`line;":",string x`line;""],": ",x`error;};

problems:{[d]
  / the policy in d, or exit 1 listing what is wrong with it
  if[count e:qsp.check d;
    -2"policy in ",d," does not load:";
    showproblem each e;
    exit 1];
  :qsp.fromfiles d;
  };

p:problems first o`dir;
-1"policy in ",(first o`dir)," loads.\n";

/ its terms: each example query must be one the policy runs
if[count e:qsp.checkterms p;
  -2"terms.csv in ",(first o`dir)," has ",string[count e]," problem",$[1=count e;"";"s"],":";
  {-2"  ",string[x`term],": ",x`problem} each e;
  exit 1];

/ agent users: with strictcolumns off, a where clause may test columns the user cannot select, and
/ an agent can ask question after question. A warning, not a failure: some policies need it off
if[count e:qsp.agentlint p;
  -2"warning: strictcolumns is off, and agentgroup ",string[p[`config;`agentgroup]],"'s users can test hidden columns in a where clause:";
  {-2"  ",string[x`user]," on ",string[x`tbl],": ",", " sv string x`hidden} each e;
  -2"  set strictcolumns to 1b in config.csv, or accept the risk for these users\n"];

/ its tests: checked always, run with -test
if[count e:qsp.checktests first o`dir;
  -2"tests.csv in ",(first o`dir)," has ",string[count e]," problem",$[1=count e;"";"s"],":";
  showproblem each e;
  exit 1];
T:qsp.tests first o`dir;
if[count T;
  $[`test in key o;
    [R:qsp.runtests[p;T];
      -1"== tests: ",string[sum R`pass]," of ",string[count R]," pass";
      {-2"  FAIL tests.csv:",string[x`line],"  ",string[x`user],"> ",x[`query],"\n       expected ",string[x`expect],
        $[count x`value;" ",x`value;""],", got ",x[`got],$[count x`note;"\n       (",x[`note],")";""]} each select from R where not pass;
      if[not all R`pass;exit 1];
      -1""];
    -1"== tests: ",string[count T]," in tests.csv, well formed - run them with -test, loading the data with -init\n"]];
-1"== who can read what";
show qsp.access[p;$[`user in key o;`$o`user;`]];
/ what each user's brief tells them, and what it withholds: descriptions and terms naming
/ something a user cannot see are not told to them (api.describe)
-1"\n== what each user is told";
us:$[`user in key o;`$o`user;exec distinct user from qsp.access[p;`]];
show {flip {$[0h=type x;{$[count x;", " sv string x;"-"]} each x;x]} each flip x} {[p;u] qsp.told[p;u]}[p] each us;
if[`was in key o;
  w:problems first o`was;
  -1"\n== what changes, from ",first[o`was]," to ",first o`dir;
  show $[count d:qsp.diff[w;p];d;"nothing"]];
exit 0;
