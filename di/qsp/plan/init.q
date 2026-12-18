/ di.qsp.plan - a compiled query, split across the processes that hold its rows and signed for them
/   c:catalogue file               where each logical table's rows live, from a CSV (below)
/   parts[p;c;pl]                  (via;((source;expr);...)): the processes compiled plan pl reads,
/                                  each with the q it evaluates there. Signals when it cannot be split
/   r:ring dir                     the plan keys of one executor class: dir/<kid>.key, 32 bytes each
/   seal[r;pl;via;parts;ttl;ph]    the plan as an executor takes it, signed with r's newest key
/   unsealed[r;s]                  "" if s is a plan signed with a key in r and unchanged, else why not
/ The compiler holds the policy and no data. It rewrites a query as its user (qsp.compile), and this
/ turns the rewrite into what the estate's own processes run: today's rows on an RDB, earlier days
/ on an HDB, routed by a gateway. The policy is over logical tables, never processes; where a
/ table's rows are is the catalogue's, and changes - the RDB's rows move to the HDB every night -
/ without the policy changing

/ catalogue.csv: table,source,rows,via - lines that are blank or start with # are ignored
/   table    a logical table of the policy
/   source   the process that holds those rows, as the executor names it (rdb1, hdb)
/   rows     today    the policy clock's date only, held without the partition column - an RDB.
/                     qsp adds the column, so a query reads the same either side of end of day
/            history  every date before today - an HDB, partitioned by the policy's column
/            all      the table is not partitioned
/   via      the executor class that routes to source: the gateway that takes the plan. A class
/            has its own plan key, so a key held by one class signs nothing another runs
/ A query reads today, earlier days or both by its constraints on the partition column, as q prunes
/ partitions: date=d, date within (a;b), date in ds, date<d. One that reads both is split into a
/ part per source only when its parts can simply be appended - a plain select of one table, or
/ one grouped by the partition column - and
/ refused otherwise, with what to ask instead: an aggregation over today and history, or a join of
/ tables on two processes, cannot be assembled from the parts' results

tree:use`..core.tree;
ord:use`..core.order;
pol:use`..policy;
rcpt:use`..receipt;

/ ------------------------------------------------------------------ the catalogue

catalogue:{[f]
  h:hsym $[10h=type f;`$f;f];
  tree.chk[not ()~key h;"catalogue not found: ",1_string h];
  l:read0 h;
  l:l where not (0=count each trim each l)or "#"=first each l;
  tree.chk[count l;"catalogue ",(-3!f)," is empty"];
  tree.chk[(first l)~"table,source,rows,via";"catalogue's header must be table,source,rows,via"];
  c:flip `table`source`rows`via!("SSSS";",") 0: 1_l;
  tree.chk[all c[`rows] in `today`history`all;"a catalogue row's rows is today, history or all"];
  tree.chk[not any null raze value flip c;"a catalogue row needs every field"];
  tree.chk[(count c)=count distinct `table`rows#c;"a catalogue names each table's today, history or all rows once"];
  :c;
  };

/ ------------------------------------------------------------------ which rows a query reads

/ how far back a date constraint is tested: a hundred years of days
span:36525;

/ the dates of the partition column the base queries bs of table t select, among the span of days
/ to today d, as (today;history): a query with no constraint on the column reads both
reads:{[p;t;d;bs]
  ti:pol.info[p;t];
  pc:ti`partition;
  ds:d-til span;
  m:raze {[ti;pc;ds;b]
    k:(tree.getc b 2) where ord.partfixed[ti] each tree.getc b 2;
    :$[count k;?[([]date:ds);{@[x;1;:;`date]} each k;();`date];ds]}[ti;pc;ds] each bs;
  :(d in m;any m<d);
  };

/ the catalogue row for table t's rows r: today, history or all
holder:{[c;t;r]
  h:select from c where table=t,rows=r;
  tree.chk[count h;"no process in the catalogue holds ",string[t],$[r=`all;"";r=`today;" for today";" before today"]];
  :first h;
  };

/ ------------------------------------------------------------------ the parts

/ the plan's expression for an RDB, which holds one day and no partition column. Each base query
/ over a today table becomes a read of the table itself (rdbread): its date constraints are decided
/ here, against the day the RDB holds, and the column's value, where the query uses it, is that
/ day for each row the select keeps - so the RDB filters its own rows and copies nothing. What
/ that cannot express is read as before, from update date:d from t: the query's constraints and
/ columns then mean on the RDB what they mean on the HDB. td: table -> that day
addcolumn:{[p;td;x]
  :tree.mapbase[{[p;td;q]
    if[not q[1] in key td;:q];
    pc:pol.info[p;q 1]`partition;
    / mapbase looks inside what this returns, and finds the update: leave it be
    if[(q[0]~tree.updop)and((enlist pc)~key q 4)and()~q 2;:q];
    :rdbread[p;td q 1;pc;q]}[p;td];x];
  };

/ d+0*i: the partition column as the HDB reads it, one value per row the select keeps - in a by
/ query, per group. An atom would not do: select n:count sym, date from t returns a row per input
/ row on the HDB, and one row with d an atom. Nor would (count i)#d: q takes a column that calls
/ count for an aggregate, and returns one row of lists
pcvalue:{[d] :(first parse "x+y";d;(first parse "x*y";0;`i));};
/ the names x references outside the queries it holds - a sub-select's own columns are its own
outerrefs:{[x]
  :$[tree.isquery x;`symbol$();
    -11h=type x;enlist x;
    (11h=type x)&1<count x;x;
    (0h=type x)&1<count x;raze .z.s each x;
    99h=type x;raze .z.s each value x;
    `symbol$()];
  };
/ x with each reference to pc outside its queries replaced by e. Only the items that hold one are
/ rebuilt: q would make a general list of symbols a symbol vector, which evaluates differently
subst:{[pc;e;x]
  if[not pc in outerrefs x;:x];
  if[x~pc;:e];
  if[99h=type x;:(key x)!.z.s[pc;e] each value x];
  if[0h=type x;:@[x;where {[pc;y] pc in outerrefs y}[pc] each x;.z.s[pc;e]]];
  :x;
  };
/ a symbol vector of two or more is a call that collapsed: one naming pc cannot be rewritten
/ item by item
incall:{[pc;x]
  :$[tree.isquery x;0b;
    (11h=type x)&1<count x;pc in x;
    0h=type x;any .z.s[pc] each x;
    99h=type x;any .z.s[pc] each value x;
    0b];
  };
/ base query q of today table t, for the RDB holding day d
rdbread:{[p;d;pc;q]
  old:@[q;1;:;(tree.updop;q 1;();0b;(enlist pc)!enlist d)];
  / a select: not exec, distinct, select[n] or a sort, whose columns are named
  if[not (5=count q)and(q[0]~tree.selop)and(99h=type q 4)and(0<count q 4)and(0b~q 3)or 99h=type q 3;:old];
  ti:pol.info[p;q 1];
  w:tree.getc q 2;
  f:ord.partfixed[ti] each w;
  k:w where f;
  / a constraint false for the day: the read selects nothing, as it does on the column
  if[count k;if[0=count ?[([]date:enlist d);{@[x;1;:;`date]} each k;();`date];:old]];
  r:w where not f;
  / the column used in a where clause some other way: it has to be there
  if[pc in raze outerrefs each r;:old];
  if[incall[pc;q 4]or $[99h=type q 3;incall[pc;q 3];0b];:old];
  e:pcvalue d;
  q[2]:tree.setc r;
  if[99h=type q 3;q[3]:subst[pc;e;q 3]];
  q[4]:subst[pc;e;q 4];
  :q;
  };

/ the day each today table's RDB holds: the last date it reported (h: source -> dates, read from
/ the processes), or the policy clock's date until it has reported
todays:{[p;c;h]
  d:`date$p[`config;`clock][];
  t:select table, source from c where rows=`today;
  :t[`table]!{[h;d;s] $[s in key h;$[count h s;last h s;d];d]}[h;d] each t`source;
  };

parts:{[p;c;pl] :partsheld[p;c;()!();pl];};

/ the parts, given what each source holds now, h: source -> its dates. Today is the day the
/ table's RDB holds; every earlier day is history's
partsheld:{[p;c;h;pl]
  rw:pl`rewritten;
  td:todays[p;c;h];
  d0:`date$p[`config;`clock][];
  bs:tree.basequeries rw;
  ts:distinct `symbol$bs[;1];
  tree.chk[count ts;"the query reads no table"];
  / each table's holders: today's, history's, or all of it
  hs:raze {[p;c;td;d0;bs;t]
    if[null pol.info[p;t]`partition;:enlist holder[c;t;`all]];
    r:reads[p;t;$[t in key td;td t;d0];bs where t=`symbol$bs[;1]];
    / no date at all - a filter's embargo and the query's own date disagree - reads nothing, as
    / it would in process: the history process answers with the table's columns and no rows
    if[not any r;r:01b];
    :(holder[c;t] each `today`history where r) }[p;c;td;d0;bs] each ts;
  hs:distinct hs;
  vias:distinct hs`via;
  tree.chk[1=count vias;"the query reads tables reached through different executors (",(", " sv string vias),"): query each separately"];
  srcs:distinct hs`source;
  / one process: the whole plan runs there
  if[1=count srcs;
    e:$[`today in hs`rows;addcolumn[p;td;pl`expr];pl`expr];
    :(first vias;enlist (first srcs;e);::)];
  / a plain select of one table over today and earlier days: two parts, appended by the executor -
  / one read as the user wrote it. A row filter's sub-select is the policy's, and reads each day's
  / rows beside that day's (walk.q's samepartitions), so it splits with the query; a nested select
  / of the user's would read only its own process's days in each part
  uq:$[10h=type pl`query;@[parse;pl`query;{()}];pl`query];
  one:(1=count tree.basequeries uq)and(rw~first bs)and appendable[p;rw]and 2=count pl`expr;
  if[one and all 1=exec count distinct source by rows from hs;
    hi:first select from hs where rows=`history;
    tdy:first select from hs where rows=`today;
    :(first vias;((hi`source;pl`expr);(tdy`source;addcolumn[p;td;pl`expr]));::)];
  / anything else: each part that reads from one process is a step, run there, and what joins them
  / is the glue, evaluated on their values by whoever runs the plan
  tree.chk[2=count pl`expr;"the query reads from several processes, and mingroup's count cannot be made across them: query one process at a time"];
  nu:usernested uq;
  r:stepsof[p;c;td;d0;nu;rw];
  :(first vias;r 1;r 0);
  };

/ whether read x's results over today and earlier days can simply be appended: a plain select, or
/ one grouped by the partition column itself - each day's groups are all on one process, so the
/ parts' groups never meet. select by date, orderId ... and select n:count i by date ... split;
/ by sym, or by date.month, do not
appendable:{[p;x]
  / a read of a table itself: q's and does not stop early, so this is asked of any query
  if[not tree.isquery x;:0b];
  if[not -11h=type x 1;:0b];
  if[0b~x 3;:99h=type x 4];
  if[not (99h=type x 3)and(99h=type x 4)or()~x 4;:0b];
  pc:pol.info[p;x 1]`partition;
  :$[null pc;0b;any pc~/:value x 3];
  };

/ the tables whose reads, as the user wrote them, hold a read of their own: a sub-select in a
/ where clause. Such a read is not split across today and history
usernested:{[uq] :distinct `symbol${[b] $[count raze tree.basequeries each 2_b;enlist b 1;()]} each tree.basequeries uq;};

/ the holders of base read b - one per process it reads - and of every read in x
readholders:{[p;c;td;d0;b]
  t:b 1;
  if[null pol.info[p;t]`partition;:enlist holder[c;t;`all]];
  r:reads[p;t;$[t in key td;td t;d0];enlist b];
  if[not any r;r:01b];
  :holder[c;t] each `today`history where r;
  };
holdersin:{[p;c;td;d0;x] :distinct raze readholders[p;c;td;d0] each tree.basequeries x;};

ujfn:first parse "a uj b";
/ a step: subtree x, which reads from one process, run there. Its place in the glue is
/ (`.qsp.step;id), which the runner fills with its value
onestep:{[p;td;hs;x]
  id:first -1?0Ng;
  e:$[`today in hs`rows;addcolumn[p;td;x];x];
  :((`.qsp.step;id);enlist (first hs`source;e;id));
  };
/ (glue;steps) for subtree x: the largest parts that read from one process each, as steps
stepsof:{[p;c;td;d0;nu;x]
  hs:holdersin[p;c;td;d0;x];
  if[0=count hs;:(x;())];
  if[1=count distinct hs`source;:onestep[p;td;hs;x]];
  if[tree.isquery x;if[-11h=type x 1;
    t:x 1;
    on:{[hs;t] string[t]," (",(", " sv string exec distinct source from hs where table=t),")"}[hs];
    ts:distinct hs`table;
    / a read whose where clause reads another process: q evaluates it in one place
    / the tables read on a process the read of t is not on: not a row filter's sub-select, which
    / reads beside it
    os:exec distinct table from hs where not source in exec source from hs where table=t;
    / q cuts a signal at 254 characters: these say what to do in fewer
    tree.chk[(all hs[`rows] in `today`history)and all 1=exec count distinct source by rows from hs;
      "the read of ",string[t]," holds a sub-select of ",(", " sv on each os),", on another process: join instead - ",
      "(select ... from ",string[t]," ...) ij select by key from ",(string first os)," - or query it first"];
    / today and earlier days of one read: two steps, appended, when it is a plain select or grouped
    / by date
    pc:string pol.info[p;t]`partition;
    tree.chk[appendable[p;x]and not t in nu;
      "the query reads ",(on t)," - today's rows and earlier days are on different processes: group by ",pc,
      " as well, or aggregate a plain select - select ... by ... from (select ... from ",string[t]," where ",pc," within ...)"];
    a:onestep[p;td;select from hs where rows=`history;x];
    b:onestep[p;td;select from hs where rows=`today;x];
    :((ujfn;a 0;b 0);a[1],b 1)]];
  if[99h=type x;r:.z.s[p;c;td;d0;nu] each value x;:((key x)!r[;0];raze r[;1])];
  if[0h=type x;r:.z.s[p;c;td;d0;nu] each x;:(r[;0];raze r[;1])];
  :(x;());
  };

/ ------------------------------------------------------------------ what each source holds

/ statsfn[full]: what a source reports about itself, evaluated there - in a plan the planner seals.
/ Always its memory (.Q.w), timeout (\T), threads (\s), the dates it holds (an HDB's partitions,
/ another process's day) and the rows of each table that is not partitioned, which q counts at
/ once. With full, also each partitioned table's rows per partition, from .Q.cn (q keeps them once
/ counted, so only a new partition is read), and the distinct values of each symbol column in the
/ latest partition, or the whole of any other table. Nothing else is read: no query's work, and no
/ column but those symbols of one day. Self-contained: it runs where qsp is not
statsfn:{[full]
  pt:@[get;`.Q.pt;`symbol$()];
  ts:tables`.;
  r:`mem`timeout`threads`dates`at!(.Q.w[];system"T";system"s";$[count pt;`date$.Q.pv;enlist .z.D];.z.p);
  np:ts except pt;
  nr:([]table:np;part:(count np)#0Nd;rows:{count get x} each np);
  if[not full;:r,enlist[`rows]!enlist nr];
  hr:raze {[t] ([]table:t;part:`date$.Q.pv;rows:.Q.cn get t)} each pt;
  / x, not t: meta has a column t
  sc:{[x] exec c from meta x where t="s"};
  card:raze {[pt;sc;t]
    c:sc t;
    if[0=count c;:([]table:`symbol$();col:`symbol$();n:`long$())];
    v:$[t in pt;?[t;enlist (=;.Q.pf;last .Q.pv);0b;c!c];?[t;();0b;c!c]];
    :([]table:(count c)#t;col:c;n:{count distinct x} each v c)}[pt;sc] each ts;
  :r,`rows`card!(hr,nr;card);
  };

/ the dates of ds that base query b of table t reads, by its constraints on the partition column
datesread:{[p;t;ds;b]
  ti:pol.info[p;t];
  k:(tree.getc b 2) where ord.partfixed[ti] each tree.getc b 2;
  :$[count k;?[([]date:ds);{@[x;1;:;`date]} each k;();`date];ds];
  };

/ the rows base query x reads, from the sources' reports st: source -> what it reported. Each
/ process that holds its rows counts its table: an HDB the partitions x reads, any other all of it.
/ 0N when a source has not reported
statrows:{[p;c;td;d0;st;x]
  t:x 1;
  hs:readholders[p;c;td;d0;x];
  if[not all hs[`source] in key st;:0N];
  :sum {[p;st;x;t;h]
    s:st h`source;
    if[not `rows in key s;:0N];
    rs:select from s[`rows] where table=t;
    if[`history=h`rows;
      ds:datesread[p;t;exec part from rs where not null part;x];
      :exec sum rows from rs where part in ds];
    :exec sum rows from rs}[p;st;x;t] each hs;
  };

/ the most groups grouped base query b can return: the product of its by columns' distinct values -
/ the partition column's the dates it reads, another column's as the sources reported it. 0N when
/ any is unknown
groupbound:{[p;c;td;d0;st;b]
  if[not 99h=type b 3;:0N];
  t:b 1;
  pc:pol.info[p;t]`partition;
  hs:readholders[p;c;td;d0;b];
  if[not all hs[`source] in key st;:0N];
  ns:{[p;td;st;hs;t;pc;b;x]
    if[not -11h=type x;:0N];
    if[x~pc;
      hd:raze {[p;st;t;b;h] if[not `history=h`rows;:enlist 0Nd];
        rs:select from st[h`source;`rows] where table=t;
        :datesread[p;t;exec part from rs where not null part;b]}[p;st;t;b] each hs;
      :count hd];
    n:{[st;t;x;s] if[not `card in key st s;:0N]; :first exec n from st[s;`card] where table=t,col=x}[st;t;x] each hs`source;
    :$[any null n;0N;max n]}[p;td;st;hs;t;pc;b] each value b 3;
  :$[any null ns;0N;prd ns];
  };

/ ------------------------------------------------------------------ results

/ glue g with each (`.qsp.step;id) replaced by a call that returns that step's value, kv: id ->
/ value - a value written into a tree as it is would be read as a call. Only a path to a step is
/ rebuilt: a rebuilt list of symbols would become a symbol vector, which q evaluates differently
fillsteps:{[kv;g]
  if[not hasstep g;:g];
  if[99h=type g;:(key g)!.z.s[kv] each value g];
  if[(2=count g)and(`.qsp.step)~first g;:({[v;y] v}[kv g 1];(::))];
  :.z.s[kv] each g;
  };
hasstep:{[g] :$[99h=type g;any .z.s each value g;0h<>type g;0b;(2=count g)and(`.qsp.step)~first g;1b;any .z.s each g];};

/ a result as an executor returns it for a plan: its value, the SHA-1 of -8! of the value, as hex,
/ and the executor's HMAC of -8!(plan id;that hash) under the key that signed the plan. Only an
/ executor holding the key can make one, so a result passed on by whoever ran the plan is the
/ executor's own
resulthash:{[v] :raze string -33!-8!v;};
attest:{[k;id;v] h:resulthash v; :`value`hash`sig!(v;h;rcpt.hex rcpt.hmac[k;-8!(id;h)]);};
isattested:{[x] :$[99h=type x;`value`hash`sig~key x;0b];};
/ the value of executor result x for sealed plan s, checked against ring r: x as attest made it,
/ or, for a plan of steps, a dictionary of each step's - then the glue, evaluated on their values
attested:{[r;s;x]
  if[count s`steps;
    tree.chk[99h=type x;"the steps' results must come as a dictionary, step id to result"];
    / not asc: on keys already in order, q sets the sorted attribute on the vector itself, which
    / the plan shares - and its bytes, and so its signature, would change
    tree.chk[((count x)=count s`steps)and(all (key s`steps) in key x)and(count x)=count distinct key x;
      "the steps' results do not match the plan's steps"];
    vals:.z.s[r] ./:flip (s[`steps] key x;value x);
    :eval fillsteps[(key x)!vals;s`glue]];
  tree.chk[isattested x;"the executor's result is not signed: run the plan with an executor that attests its results"];
  tree.chk[s[`kid] in key r;"the plan's key is not one this process holds"];
  tree.chk[(x`hash)~resulthash x`value;"the result is not the one the executor signed"];
  tree.chk[(x`sig)~rcpt.hex rcpt.hmac[r s`kid;-8!(s`id;x`hash)];"the executor's signature on the result does not match"];
  :x`value;
  };

/ ------------------------------------------------------------------ sealing

ring:{[dir]
  d:hsym $[10h=type dir;`$dir;dir];
  tree.chk[not ()~key d;"plan key directory not found: ",1_string d];
  fs:{x where x like "*.key"} key d;
  tree.chk[count fs;"no plan keys in ",1_string d];
  ks:{[d;f] read1 ` sv d,f}[d] each fs;
  tree.chk[all 32=count each ks;"a plan key must be 32 bytes"];
  :(`$-4_'string fs)!ks;
  };

/ the fields of a sealed plan, in the order they are signed; sig, last, is not
fields:`id`user`policy`issued`expires`ctx`via`query`rewritten`parts`glue`steps`kid;

seal:{[r;pl;via;ps;ttl;ph]
  k:last asc key r;
  g:$[`glue in key pl;pl`glue;::];
  st:$[`steps in key pl;pl`steps;()];
  s:fields!(first -1?0Ng;pl`user;ph;.z.p;.z.p+ttl;pl`ctx;via;pl`query;pl`rewritten;ps;g;st;k);
  s[`sig]:rcpt.hex rcpt.hmac[r k;-8!s];
  :s;
  };

unsealed:{[r;s]
  if[not 99h=type s;:"not a plan"];
  if[not (fields,`sig)~key s;:"not a plan"];
  if[not s[`kid] in key r;:"signed with a key this process does not hold"];
  if[not s[`sig]~rcpt.hex rcpt.hmac[r s`kid;-8!fields#s];:"its signature does not match"];
  :"";
  };

export:([catalogue;parts;partsheld;todays;ring;seal;unsealed;fields;stepsof;usernested;holdersin;addcolumn;statsfn;statrows;groupbound;readholders;fillsteps;resulthash;attest;isattested;attested]);
