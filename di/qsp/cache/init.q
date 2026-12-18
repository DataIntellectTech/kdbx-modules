/ di.qsp.cache - policed queries' results, kept by the md5 of the tree qsp rewrote
/   .z.pg:.z.ps:wrap f    before qsp.serve: f evaluates (eval;tree) - eval, or a gateway's handle
/   setup d               dir: a directory to keep results in too ("" for memory only); maxbytes,
/                         the largest result kept; maxmem, the memory they may use; maxrefresh,
/                         the results check evaluates again at most, dropping the rest
/   watch[]               keep each result with what it depends on, fingerprinted by di.state
/   check[]               evaluate again the results whose dependencies changed (see below)
/   clear[]   stats[]
/   entries[]             the results in memory: id (the key), size, when kept, hits, its tree, what it depends on
/   result k  depsof k    a kept result's value (memory, else disk); its dependencies' fingerprints
/   disk[]                the results in dir: id, bytes, and whether each is also in memory
/ qsp evaluates each policed query as (eval;tree), with the .z.pg or .z.ps it found at serve. The
/ tree is qsp's rewrite: the user's row filters and columns are in it, and its clock and user are
/ literals, so its md5 matches another query's only when both read the same rows. A query, or a
/ part of one, that reads only partitioned tables and no .z name is looked up in memory, then at
/ dir/<first 8 hex of the md5>/<the rest>. One whose parts were all kept - a script's steps, run
/ before it - is answered here, by evaluating only what joins them. Anything else goes to f whole,
/ as without the cache, and its result is kept.
/ What a result depends on: the functions its tree calls (a row filter's deskof), what they read
/ in turn (deskheads), and .Q.pv when it reads a range of partitions rather than a list. With
/ watch, each result is kept with di.state fingerprints of those, taken where the query is
/ evaluated: through f, so a gateway fingerprints its own. check takes them again and compares
/ them with di.state's diff. A result read from disk is checked before it is used. di.state does
/ not see a partition's data change on disk: clear when one is rewritten

tree:use`..core.tree;

C:([dir:"";maxbytes:50000000;maxmem:1000000000;maxrefresh:100]);
mem:(`symbol$())!();
sizes:(`symbol$())!`long$();
/ key -> name!fingerprint of what the result depends on, when watched. Seeded with a generic null:
/ dictionaries alike would collapse into a table, and refuse one with other keys
deps:(1#`)!enlist(::);
trees:(`symbol$())!();      / key -> the tree, to evaluate again and to look at
keptat:(`symbol$())!`timestamp$();
nhits:(`symbol$())!`long$();
S:`hits`joined`misses`kept`refreshed`dropped!0 0 0 0 0 0;
F:{[m] value m};            / the evaluator wrap was given
W:0b;                       / watching
st:(::);                    / di.state, once watched

setup:{[d] .z.m.C:C,d;};
stats:{[] :S,`entries`bytes`watched!(count mem;sum sizes;W);};
watch:{[] .z.m.st:@[use;`di.state;{'"qsp: watch needs di.state on QPATH, at di/state (",x,")"}]; .z.m.W:1b;};

/ ------------------------------------------------------------------ dependencies

/ name!(type;count;attribute;serialised size;md5) - di.state's fingerprint - of names ns, and of
/ every global a function among them reads, to the end: `missing for a name with no value. It
/ uses nothing of this module, so it can be evaluated by a gateway, as a query is
depfp:{[ns]
  pt:@[value;`.Q.pt;`symbol$()]; ns:(),ns;
  / a function's globals, after the namespace it was defined in, and the names its constants hold:
  / a select inside it reads its table as a name, not a global
  refs:{[f] v:value f; :(1_v 3),{$[-11h=type x;enlist x;11h=type x;x;0h=type x;raze .z.s each x;99h=type x;raze .z.s each value x;`symbol$()]} 4_-1_v;};
  seen:`symbol$();
  while[count ns:(distinct ns) except seen,pt,`;
    seen,:ns;
    ns:raze {[refs;n] v:@[get;n;{::}]; :$[100h=type v;refs v;`symbol$()];}[refs] each ns];
  fp:{[n] r:@[{(1b;get x)};n;{(0b;::)}]; if[not r 0;:`missing]; x:r 1; s:@[-22!;x;0N];
    :(type x;@[count;x;0N];@[attr;x;`];s;$[s within 0 10000000;md5 "c"$-8!x;0#0x00]);};
  :seen!fp each seen;
  };
fpnow:{[ns] :F (eval;(depfp;enlist ns));};

/ the names tree x depends on: each function it calls by name, and .Q.pv if a read of a
/ partitioned table is bounded by anything but = or in
calls:{[x] :$[99h=type x;raze .z.s each value x;0h<>type x;`symbol$();($[-11h=type first x;enlist first x;`symbol$()]),raze .z.s each x];};
ranged:{[r] c:first tree.getc r 2; :not $[0h=type c;any (first c)~/:(=;in);0b];};
rootsof:{[x] :distinct calls[x],$[any ranged each tree.basequeries x;enlist`.Q.pv;`symbol$()];};

/ fingerprints as a di.state state, for its diff: a missing name is not in it
asstate:{[f] f:(where not f~\:`missing)#f; :`ns`vars`attrs`views`sys`fp!(`symbol$();f;(key f)!count[f]#`;`symbol$();()!();1b);};
changed:{[cur;f] :not all (value f)~'cur key f;};

/ ------------------------------------------------------------------ keeping
keyof:{[x] :`$raze string md5 "c"$-8!x;};
path:{[k] s:string k; :hsym`$C[`dir],"/",(8#s),"/",8_s;};

forget:{[k]
  .z.m.mem:(enlist k) _ mem; .z.m.sizes:(enlist k) _ sizes; .z.m.deps:(enlist k) _ deps;
  .z.m.trees:(enlist k) _ trees; .z.m.keptat:(enlist k) _ keptat; .z.m.nhits:(enlist k) _ nhits;
  };
remember:{[k;x;v;n;f]
  .z.m.mem[k]:v; .z.m.sizes[k]:n; .z.m.trees[k]:x; .z.m.keptat[k]:.z.p; .z.m.nhits[k]:0;
  if[W;.z.m.deps[k]:f];
  while[C[`maxmem]<sum sizes;forget first key sizes];
  };
/ (1b;value) kept for tree x with key k, or (0b;::). One from disk is used only if what it
/ depends on has not changed since it was kept
fetch:{[k;x]
  if[k in key mem;.z.m.nhits[k]+:1;:(1b;mem k)];
  if[0=count C`dir;:(0b;::)];
  if[()~key p:path k;:(0b;::)];
  r:@[{(1b;-9!read1 x)};p;{(0b;::)}];
  if[not r 0;:r];
  if[not $[0h=type r 1;2=count r 1;0b];:(0b;::)];
  f:r[1;0]; v:r[1;1];
  if[W and count f;if[changed[fpnow key f;f];:(0b;::)]];
  remember[k;x;v;-22!v;f];
  :(1b;v);
  };
keep:{[k;x;v]
  if[C[`maxbytes]<n:-22!v;:()];
  f:$[W;fpnow rootsof x;()!()];
  remember[k;x;v;n;f];
  / one file of q's serialised form: set would write a general list as several
  / enumerations come back as symbols, as from a gateway
  if[count C`dir;@[{x 1: -8!y}[path k];(f;v);{}]];
  .z.m.S[`kept]+:1;
  };
drop:{[k] forget k; if[count C`dir;@[hdel;path k;{}]]; .z.m.S[`dropped]+:1;};

/ evaluate again each result whose dependencies changed, up to maxrefresh, and drop the rest:
/ di.state's report of what changed, and the keys refreshed and dropped
check:{[]
  if[not W;'"qsp: call watch first"];
  ds:(1#`)_deps;
  if[0=count ds;:`changes`refreshed`dropped!(st.diff . 2#enlist asstate ()!();`symbol$();`symbol$())];
  old:(,/)value ds;
  cur:fpnow key old;
  ks:where changed[cur] each ds;
  rf:C[`maxrefresh] sublist ks;
  ok:{[k] x:trees k; r:@[{(1b;F (eval;x))};x;{(0b;::)}]; $[r 0;[keep[k;x;r 1];.z.m.S[`refreshed]+:1;1b];[drop k;0b]]} each rf;
  drop each ks except rf;
  :`changes`refreshed`dropped!(st.diff[asstate old;asstate cur];rf where ok;(ks except rf),rf where not ok);
  };

clear:{[]
  forget each key mem;
  if[0=count d:C`dir;:()];
  ks:k where 8=count each string k:key hsym`$d;
  {[d;s] p:d,"/",string s; {hdel hsym`$x} each (p,"/"),/:string key hsym`$p; hdel hsym`$p}[d] each ks;
  };

/ ------------------------------------------------------------------ looking inside
entries:{[]
  k:key mem;
  :([]id:k;bytes:sizes k;keptat:keptat k;hits:nhits k;tree:trees k;deps:{$[x in key deps;key deps x;`symbol$()]} each k);
  };
/ the file a key is kept in, read: (fingerprints;value)
fromdisk:{[k] if[0=count C`dir;'"qsp: the cache keeps nothing on disk: no dir"]; :-9!read1 path k;};
result:{[k] :$[k in key mem;mem k;last fromdisk k];};
depsof:{[k] :$[k in key deps;deps k;first fromdisk k];};
disk:{[]
  e:([]id:`symbol$();bytes:`long$();inmem:`boolean$());
  if[0=count d:C`dir;:e];
  ds:k where 8=count each string k:key hsym`$d;
  ks:raze {[d;s] `$string[s],/:string key hsym`$d,"/",string s}[d] each ds;
  :([]id:ks;bytes:hcount each path each ks;inmem:ks in key mem);
  };

/ ------------------------------------------------------------------ the tree
syms:{[x] :$[-11h=type x;enlist x;11h=type x;x;0h=type x;raze .z.s each x;99h=type x;raze .z.s each value x;`symbol$()];};
cacheable:{[x]
  if[0=count tree.basequeries x;:0b];
  if[not all (tree.basetables x) in @[value;`.Q.pt;`symbol$()];:0b];
  :not any (syms x) like ".z.*";
  };
isread:{[x] :$[tree.isquery x;-11h=type x 1;0b];};
/ qsp's bounds on a result: a function applied to the query, and with mingroup to its count query
/ too. A query cannot hold a lambda, so a lambda or projection at the head of the tree is qsp's
isbound:{[x] :$[0h=type x;$[(count x) in 2 3;(type first x) in 100 104h;0b];0b];};
/ a kept value, in a tree: a call that returns it - a list in a tree would be read as a call
quote:{[v] :({[v;x] v}[v];::);};

/ (s;y): x with each part kept put in its place. s is 0 when x reads nothing, 1 when every read
/ in it was kept, 2 when one was not. A read itself is never evaluated here: its table is not
sub:{[x]
  if[0=count tree.basequeries x;:(0;x)];
  if[cacheable x;r:fetch[keyof x;x];if[r 0;:(1;quote r 1)]];
  if[isread x;:(2;x)];
  if[not (type x) in 0 99h;:(2;x)];
  rs:sub each $[99h=type x;value x;x];
  :(max rs[;0];$[99h=type x;(key x)!rs[;1];rs[;1]]);
  };

wrap:{[f]
  .z.m.F:f;
  :{[m]
    if[not $[0h=type m;$[2=count m;(eval)~first m;0b];0b];:F m];
    x:m 1;
    / qsp's bounds: the query goes through the cache as if it came alone, so its parts are kept
    / and found as a script's steps are, and the bounds are applied here, to its value. Without
    / the cache, the bounds run where the query is evaluated
    if[isbound x;if[all cacheable each 1_x;
      :$[2=count x;(first x) .z.s (eval;x 1);(first x)[.z.s (eval;x 1);.z.s (eval;x 2)]]]];
    if[not cacheable x;:F m];
    r:fetch[k:keyof x;x];
    if[r 0;.z.m.S[`hits]+:1;:r 1];
    / every part kept: only what joins them is evaluated, here
    if[not isread x;
      s:sub each x;
      if[1=max s[;0];
        r:@[{(1b;eval x)};s[;1];{(0b;x)}];
        if[r 0;.z.m.S[`joined]+:1;keep[k;x;r 1];:r 1]]];
    .z.m.S[`misses]+:1;
    v:F m;
    keep[k;x;v];
    :v;
    };
  };

export:([wrap;setup;watch;check;clear;stats;keyof;depfp;entries;result;depsof;disk]);
