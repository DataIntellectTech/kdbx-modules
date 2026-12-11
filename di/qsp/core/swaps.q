/ di.qsp.core.swaps - every q function qsp swaps for a wrapper of its own
/ Some q primitives are dangerous in one of their overloads, and some joins are slow, or silently
/ wrong, as a model writes them. qsp swaps each for a wrapper, and every wrapper is defined here,
/ with the registry of what it replaces. They are swapped at two points:
/ - secure: as the walker rewrites the tree (walk.q), where the call's shape says whether to swap
/   (? with two arguments, the grade in select[<c]). The swap is part of the permission check, so
/   it is in the tree qsp audits and returns as rewritten; qsql.q prints each wrapper back as the
/   function it replaced, so the text says what was written
/ - execute: only in what runs (execute, from init.q's compilex), after the rewrite. They change
/   nothing a user may see - they make a join fast and its answer right - so the audited tree keeps
/   the call as written
/ Every wrapper is self-contained - it names no global - because a plan is run by an executor that
/ has no qsp (plan/init.q). A wrapper that refuses signals "qsp: ...", or "aj: ..." for a join

tree:use`..tree;

/ ------------------------------------------------------------------ secure
/ not on a symbol is hdel: q tells the two apart only by the argument's type, so not is swapped
/ wherever it appears, and refuses a symbol. not on a symbol is an error in q anyway, so refusing
/ it costs nothing and closes file deletion
notsafe:{$[11h=abs type x;'"qsp: not cannot be applied to a symbol";not x]};

/ the grade of a select[<c] or select[>c] sort is hopen or hclose when q applies it to an atom:
/ select[<5000] opens a connection, select[>3] closes handle 3. These only sort
ascsafe:{$[0>type x;'"qsp: a sort must be by a column, not an atom";iasc x]};
descsafe:{$[0>type x;'"qsp: a sort must be by a column, not an atom";idesc x]};

/ x?y with a symbol on the left extends the enumeration it names, and from an atom on the left
/ rolls or deals from the list a symbol on the right names. A list on the left finds
findsafe:{[x;y]
  if[-11h=type x;'"qsp: a symbol cannot be used as the left of ? - q would extend the enumeration it names"];
  if[(0>type x)&-11h=type y;'"qsp: a symbol cannot be the right of ? here - q would read it as the name of a global"];
  x?y};

/ the walker's swap for a function it meets in the tree: not, wherever it is. The others depend on
/ the shape of the call, so the walker swaps them where it reads that shape (walk.q's guarded and
/ sortslot)
secure:{[f] :$[f~not;notsafe;f];};

/ ------------------------------------------------------------------ execute
/ q's as-of joins - aj, aj0, ajf, ajf0 - are each .Q.ajf0 with two flags. Called as q documents
/ them they are fast, but a query written by a model often is not: aj[c1..cn;t1;t2] matches
/ c1..cn-1 exactly and takes the last cn at or before, it uses the attribute of only the FIRST
/ key, and it needs t2 sorted by cn within c1..cn-1. A first key without p# or g# (the partition
/ column, say: `date`sym`time) makes it a linear scan - measured, 38,000 times slower on a day of
/ quotes, and q's timeout cannot stop it - and an unsorted t2 gives a wrong answer silently.
/ So each is captured here, by value, when qsp loads, and every call to one in a query runs as
/ asofsafe projected on it
asofs:$[100h=type @[value;`.Q.ajf0;0];(aj;aj0;ajf;ajf0);()];
if[0=count asofs;-2"qsp: .Q.ajf0 is not defined - as-of joins run as written, unprepared"];

/ asofsafe[o;x;y;z] -> o[x;y;z], the as-of join o (aj, aj0, ajf or ajf0) on keys x of tables y
/ and z, with z prepared as aj needs it. The exact keys are matched for equality, so their order
/ does not change the result, and one that holds the same single value on both sides matches
/ every row: it is dropped. The first remaining is one z has p# or g# on, else z's most
/ distinct; z is sorted by the as-of key within the exact keys if it is not, and g# is applied to
/ the first exact key if it has neither attribute. Column names are not assumed: the as-of key is
/ the last one
asofsafe:{[o;x;y;z]
  x:(),x;
  if[(1>=count x)or(not 98h=type y)or not (type z) in 98 99h;:o[x;y;z]];
  z:0!z;
  if[count m:x except cols y;'"aj: the left side has no column ",(" " sv string m)," to join on"];
  if[count m:x except cols z;'"aj: the right side has no column ",(" " sv string m)," to join on"];
  e:-1_x;a:last x;
  / an exact key that is one value, the same on both sides, matches every row
  one:{[y;z;c] u:distinct z c;:(1=count u)&(all (y c)=first u)};
  e:e where not one[y;z] each e;
  if[count e;
    / the key aj looks up by first: one with an attribute it uses, else the most distinct
    i:$[any b:(attr each z e) in `p`g;first where b;first idesc {count distinct x} each z e];
    e:(e i),e _ i];
  / sorted by the as-of key within the exact keys: overall, or in one contiguous run per key
  v:z a;
  up:all (1_v)>=-1_v;
  if[(not up)&count e;
    / a run starts where any exact key changes; each key must be one run, ascending within it
    r:any differ each z e;
    up:((sum r)=count distinct e#z)&all (1_r)|(1_v)>=-1_v];
  if[not up;z:(e,a) xasc z];
  if[count e;if[not (attr z first e) in `p`g;z:@[z;first e;`g#]]];
  :o[e,a;y;z];
  };

/ wj and wj1 look up their right-hand table by its first key, as aj does: a multi-partition select
/ has lost its p#, so g# is applied to that key if it has neither attribute
wjs:(wj;wj1);
wjsafe:{[f;w;k;l;rs]
  if[(0h=type rs)&(0<count rs)&(1<count k)&(-11h=type c:first k);
    r:first rs;
    if[(98h=type r)&(c in cols r)&not (attr r c) in `p`g; rs:@[rs;0;@[;c;`g#]]]];
  :f[w;k;l;rs];
  };

/ x, the tree that runs, with every as-of and window join swapped for its wrapper
execute:{[x]
  if[0h<>type x;:x];
  if[0=count x;:x];
  if[(4=count x)&any (first x)~/:asofs; :(asofsafe first x),.z.s each 1_x];
  if[(5=count x)&any (first x)~/:wjs; :(wjsafe first x),.z.s each 1_x];
  :.z.s each x;
  };

/ ------------------------------------------------------------------ the registry
/ every swap: the q function it replaces, by value; its wrapper; and where it is swapped. The
/ secure wrappers are printed back as their originals (original); tests read the whole list
registry:([]
  name:`not`iasc`idesc`find,`aj`aj0`ajf`ajf0`wj`wj1;
  original:(not;tree.ascop;tree.descop;value"(?)";aj;aj0;ajf;ajf0;wj;wj1);
  wrapper:(notsafe;ascsafe;descsafe;findsafe),(4#asofsafe),2#wjsafe;
  at:(4#`secure),6#`execute);

/ the function a secure wrapper replaced, for printing; anything else as it is
secured:exec wrapper from registry where at=`secure;
originals:exec original from registry where at=`secure;
original:{[w] :$[(count secured)>i:secured?w;originals i;w];};

export:([notsafe;ascsafe;descsafe;findsafe;secure;asofsafe;wjsafe;execute;registry;original;asofs]);
