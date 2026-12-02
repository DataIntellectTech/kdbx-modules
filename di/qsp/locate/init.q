/ di.qsp.locate - where in a query q's own error came from
/   at[x;q;totext;ev] -> what failed, the part's text and q with a caret under it; "" when no part fails alone
/ q names an error but not its place. To q a select is one primitive, so .Q.trp's backtrace points
/ at the start of the query, and eval of a parse tree points nowhere. So each part is evaluated
/ alone, innermost first, on the first rows of each table read: the first part that fails is the
/ place. x is qsp's rewrite of q, the user's row filters in place; totext renders a part as q-SQL;
/ ev evaluates a tree where the data is - eval in a process that holds it, or the evaluator qsp
/ serves with (a gateway's). Every value a part needs is passed in its tree as a constant, so ev
/ may run in another process. Only q's error and the part's own text come back, never a value. An
/ error that needs more rows than the sample (wsfull, stop, some length) is not found

tree:use`..core.tree;

N:100;

/ value v as a constant in a tree: a call that returns it. A symbol or a general list in a tree
/ would be read as a name or a call
lit:{[v] :({[v;x] v}[v];::);};
try:{[ev;x] :@[{(1b;x y)}[ev];x;{(0b;x)}];};
fail:{[r;what;x] :(0b;(r 1;what;x));};

/ (1b;value) of tree x on the sample, or (0b;(error;what;the part)) for the first part that fails
walk:{[ev;x]
  if[0h<>type x;:try[ev;x]];
  if[tree.isquery x;:sel[ev;x]];
  / cond evaluates only the branch taken: the whole of it is the part
  if[((first x)~($))and 3<count x;r:try[ev;x];:$[r 0;r;fail[r;"the conditional";x]]];
  / a call: its items last first, as q evaluates them, then the call
  rs:walk[ev] each reverse x;
  if[count i:where not rs[;0];:rs first i];
  v:reverse rs[;1];
  r:try[ev;lit each v];
  :$[r 0;r;fail[r;"the call";x]];
  };

/ a select (exec, update, delete): its table, each constraint in turn, each grouping, each column
sel:{[ev;x]
  t:x 1; c:tree.getc x 2; b:x 3; a:x 4;
  if[-11h=type t;
    / the first N rows, past the partition constraint qsp put first
    k:$[t in @[value;`.Q.pt;`symbol$()];1;0];
    r:try[ev;(?;t;tree.setc (k#c),enlist (<;`i;N);0b;())];
    if[not r 0;:fail[r;"the read of ",string t;$[k;first c;t]]];
    c:k _ c];
  if[not -11h=type t;
    r:walk[ev;t];
    if[not r 0;:r];
    r[1]:N sublist $[99h=type r 1;0!r 1;r 1]];
  v:r 1;
  i:0;
  while[i<count c;
    r:try[ev;(?;lit v;tree.setc enlist c i;0b;())];
    if[not r 0;:fail[r;"the where clause";c i]];
    v:r 1;
    i+:1];
  if[99h=type b;
    i:where not first each r:{[ev;v;k;e] try[ev;(?;lit v;();0b;enlist[k]!enlist e)]}[ev;v]'[key b;value b];
    if[count i;:fail[r first i;"by ",string (key b) first i;(value b) first i]]];
  if[99h=type a;
    i:where not first each r:{[ev;v;b;k;e] try[ev;(?;lit v;();b;enlist[k]!enlist e)]}[ev;v;b]'[key a;value a];
    if[count i;:fail[r first i;"column ",string (key a) first i;(value a) first i]]];
  r:try[ev;@[x;1 2;:;(lit v;tree.setc c)]];
  :$[r 0;r;fail[r;"the select";x]];
  };

/ where text s first is in q, literally - ss reads [ and * as a pattern
find:{[q;s] n:count s; :$[n;first where s~/:n#'(til 1|1+count[q]-n)_\:q;0N];};
/ where the part is in q: a column or grouping by its name, anything else by its text
place:{[q;what;s]
  n:$[what like "column *";7;what like "by *";3;0];
  :$[n;find[q;(n _ what),":"];find[q;s]];
  };

at:{[x;q;totext;ev]
  r:walk[ev;x];
  if[r 0;:""];
  e:r[1;0]; what:r[1;1];
  s:@[totext;r[1;2];{""}];
  if[what~"the call";f:@[totext;first r[1;2];{""}];if[count f;what,:" of ",f]];
  o:"'",e," in ",what,$[count s;": ",s;""];
  if[null i:place[q;what;s];:o];
  / the line it is on, and a caret under it
  b:0|1+last where "\n"=i#q;
  :o,"\n",(b _ (b+(b _ q)?"\n")#q),"\n",((i-b)#" "),"^";
  };

export:([at;walk;lit]);
