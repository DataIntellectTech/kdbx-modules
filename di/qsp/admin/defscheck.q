/ check a policy whose defs.q was edited, in a q of its own - run by the admin UI, never by hand:
/   q defscheck.q -mods DIR -dir POLICY -stubs FILE -out FILE
/ the admin process must not load an edited defs.q to check it: what it defines replaces what is
/ loaded, nothing unloads it, and a script that hangs or exits would take the page with it. So it
/ is checked here first, in a fresh q given only empty copies of the tables loaded there and the
/ functions loaded there that defs.q does not define (-stubs) - so a filter still calling a
/ function the edit deleted is caught, as a server starting from the files would catch it.
/ Writes (-out) the problems, with the line of defs.q that fails, and the names defs.q defines

o:.Q.opt .z.x;
.Q.m.SP:(enlist first o`mods),.Q.m.SP;
qsp:use`di.qsp;
d:first o`dir;

/ the tables and functions of the admin process, as stand-ins
st:get hsym`$first o`stubs;
{[n;v] n set v}'[key st;value st];
was:key get `.;

pr:@[{qsp.check[x],qsp.checktests x};d;{([]file:enlist`;line:enlist 0;error:enlist "the check failed: ",x)}];

/ defs.q's own statements, each with the line it starts on: a line starting with a space or a tab
/ goes on from the one before, / starts a comment (a / alone, a block of them up to a \ alone),
/ and a \ alone ends the script
stmts:{[l]
  r:();blk:0b;
  i:0;
  while[i<count l;
    s:l i;t:trim s;
    $[blk;if[t~enlist"\\";blk:0b];
      t~enlist"/";blk:1b;
      t~enlist"\\";i:count l;
      (0=count t)or"/"=first t;::;
      (first s)in" \t";if[count r;r[count[r]-1;1],:"\n",s];
      r,:enlist(i+1;s)];
    i+:1];
  :r;
  };

/ the line a defs.q that does not load fails on: each statement run in turn, as \l would
failsat:{[f]
  xs:stmts read0 hsym`$f;
  k:0;
  while[k<count xs;
    e:@[{value x;""};xs[k;1];{$[count x;x;"error"]}];
    if[count e;:(xs[k;0];e)];
    k+:1];
  :(0;"");
  };

df:d,"/defs.q";
if[(`defs.q in pr`file)and not ()~key hsym`$df;
  f:failsat df;
  j:where (pr[`file]=`defs.q)&0=pr`line;
  if[f 0;pr[`line]:@[pr`line;j;:;f 0];pr[`error]:@[pr`error;j;:;(count j)#enlist "does not load: ",f 1]]];

/ what it defines: the names it left in the root that were not there, and the ones it set again
now:get `.;
new:(key now) except was,`pr`stmts`failsat`df`f`j`now`new`re;
re:k where not st[k]~'now k:(key st) inter key now;
(hsym`$first o`out) set `problems`defined!(pr;asc distinct new,re);
exit 0;
