/ run di.qsp's k4unit tests, and exit 1 if any fail - for CI
/   QPATH=/path/to/kdbx-modules q di/qsp/bin/test.q -q                 every suite, each in its own process
/   QPATH=/path/to/kdbx-modules q di/qsp/bin/test.q -suite di.qsp.cache -q   one
/ A suite is a module with a test.csv: di.qsp, and its parts that keep their own (cache, locate,
/ estate). k4unit runs every test it has loaded, so each suite runs in a process of its own.
/ di.k4unit comes from the kdbx-modules repository; this repository is found from this file

/ absolute: loading a partitioned database changes directory
here:{[f] d:$[count i:where f="/";(1+last i)#f;"./"]; :$["/"=first d;d;system["cd"],"/",d];} string .z.f;
.Q.m.SP:(enlist here,"../../../"),.Q.m.SP;
suites:`di.qsp`di.qsp.cache`di.qsp.locate`di.qsp.estate;
o:.Q.opt .z.x;

if[not `suite in key o;
  / a q that exits 1 is not an error to system, so each suite's exit code is asked for, and its
  / output, from the subshell, goes to the console
  r:{[s] -1"\n=== ",string s; :(enlist"0")~last system"(q ",here,"test.q -suite ",string[s]," -q); echo $?";} each suites;
  -1"\nsuites passed: ",string[sum r],"  failed: ",", " sv string suites where not r;
  exit `long$not all r];

k4unit:use`di.k4unit;
k4unit.verbose 1;
k4unit.moduletest`$first o`suite;
r:k4unit.getresults[];
-1"\npassed: ",string[sum r`ok],"  failed: ",string sum not r`ok;
/ no results is a failure too: a test.csv that did not load, or held nothing
if[0=count r;-2"no tests ran";exit 1];
{-1"FAILED: ",.Q.s1 x`code} each select from r where not ok;
exit `long$not all r`ok;
