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
  :first stmt/[(();0b;0b);flip(1+til count l;l)];
  };
/ one line x, (line number;text), into the state (statements;in a comment block;ended)
stmt:{[a;x]
  r:a 0;s:x 1;t:trim s;
  :$[a 2;a;
    a 1;(r;not t~enlist"\\";0b);
    t~enlist"/";(r;1b;0b);
    t~enlist"\\";(r;0b;1b);
    (0=count t)or"/"=first t;a;
    (first s)in" \t";$[count r;(@[r;count[r]-1;{[s;x] (x 0;x[1],"\n",s)}s];0b;0b);a];
    (r,enlist(x 0;s);0b;0b)];
  };

/ the line a defs.q that does not load fails on: each statement run in turn, as \l would, up to
/ the first that fails - (line;error), or (0;"") if none does
failsat:{[f]
  :{[a;x] $[count a 1;a;count e:@[{value x;""};x 1;{$[count x;x;"error"]}];(x 0;e);a]}/[(0;"");stmts read0 hsym`$f];
  };

df:d,"/defs.q";
if[(`defs.q in pr`file)and not ()~key hsym`$df;
  f:failsat df;
  j:where (pr[`file]=`defs.q)&0=pr`line;
  if[f 0;pr[`line]:@[pr`line;j;:;f 0];pr[`error]:@[pr`error;j;:;(count j)#enlist "does not load: ",f 1]]];

/ what it defines: the names it left in the root that were not there, and the ones it set again
now:get `.;
new:(key now) except was,`pr`stmts`stmt`failsat`df`f`j`now`new`re;
re:k where not st[k]~'now k:(key st) inter key now;
(hsym`$first o`out) set `problems`defined!(pr;asc distinct new,re);
exit 0;
