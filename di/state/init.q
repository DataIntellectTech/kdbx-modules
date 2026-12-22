/ snapshot and track the state of a q process over time - namespaces, variables, views, system
/ settings, and optional env vars and IPC handles - with capture-time filtering, hybrid snapshots,
/ structured diffs, history/changelog tracking, and IPC attribution hooks

/ module version from the VERSION file
version:first read0`:::VERSION;

/ a random id, so a capture can recognise this module's namespace and leave it out
id:first 1?0Ng;

/ ------------------------------------------------------------------ configuration

/ runtime configuration (read with config[], update with configure[dict])
cfg:`hashlimit`valuelimit`evalviews`maxstates`maxhistory`captureenv`capturehandles`capturememlimit`aroundmode!(
  10000000;     / max serialised bytes to md5-hash in a fingerprint (0 disables md5)
  65536;        / max serialised bytes kept as a value in a hybrid snapshot
  0b;           / 0b: record view definitions without evaluating; 1b: evaluate views
  0N;           / max saved states to retain (0N = unlimited)
  10000;        / max rows retained in changelog (0N = unlimited)
  0#`;          / env var names to capture (e.g. `QHOME`QPATH`TZ)
  0b;           / 1b: capture open IPC handles from .z.W
  0b;           / 1b: capture \w memory limit
  `full         / around's capture mode: `full sees every change but copies a large table f writes to
  );

config:{[] :cfg;};

configure:{[d]
  if[not 99h=type d;'"configure expects a dictionary"];
  bad:key[d]except key cfg;
  if[count bad;'"unknown config key(s): ",", "sv string bad];
  / coerce single symbol for captureenv to symbol list
  if[`captureenv in key d;
    if[-11h=type d`captureenv;d[`captureenv]:enlist d`captureenv];
    if[not 11h=type d`captureenv;'"captureenv must be a symbol list"];
    ];
  / a limit is a positive count, or 0N for none
  {[d;k] if[k in key d;v:d k;if[not(type[v]in -5 -6 -7h)&$[null v;1b;v>0];'string[k]," must be a positive count or 0N"]];}[d]each`maxstates`maxhistory;
  if[`aroundmode in key d;if[not d[`aroundmode]in`full`hybrid`fp;'"aroundmode must be `full, `hybrid or `fp"]];
  .z.m.cfg:cfg,d;
  :cfg;
  };

/ ------------------------------------------------------------------ filtering (ignore & watch)

/ q's built-in namespaces: hundreds of functions that almost never change, and walking them is
/ most of the cost of a capture. Left out by default; unignore them to check that nothing
/ redefines a built-in (bin/check.q does)
builtins:`.q`.Q`.h`.j`.o;

/ names never captured or reported by default: the built-ins, and .z.ex and .z.ey, which the
/ debugger sets at a q)) prompt
ignorelist:builtins,`.z.ex`.z.ey;

/ allowlist: when non-empty, only matching names/namespaces are captured and reported
watchlist:0#`;

/ every name left out of captures and reports (this module's own namespace is never captured)
ignored:{[] :ignorelist;};

/ never capture or report names; a namespace hides everything below it (`. hides root, `\ hides sys)
ignore:{[names] .z.m.ignorelist:distinct ignorelist,names;:ignored[];};

/ capture and report names again
unignore:{[names] .z.m.ignorelist:ignorelist except names;:ignored[];};

/ every name on the capture/report allowlist (empty means watch everything not ignored)
watched:{[] :watchlist;};

/ restrict captures and reports to these names/namespaces (`. for root, `\ for sys settings)
watch:{[names] .z.m.watchlist:distinct watchlist,names;:watched[];};

/ remove names from the allowlist (empty list restores watching everything)
unwatch:{[names] .z.m.watchlist:watchlist except names;:watched[];};

/ does each string in s name something strictly inside namespace p?
under:{[s;p] q:string[p],".";:((count each s)>count q)&q~/:(count q)#'s;};

hidden:{[ig;names]
  / which of names ig matches: the name itself, or a namespace it is inside.
  / `. matches root variables (not starting with . or \); `\ matches system settings
  if[0=count names;:0#0b];
  if[0=count ig;:count[names]#0b];
  s:string names;
  f:first each s;
  inroot:(`. in ig)&not f in".\\";
  insys:((`$"\\")in ig)&"\\"=f;
  nsig:ig except`.,`$"\\";
  :(names in ig)|inroot|insys|(|/)[0b;under[s]each nsig];
  };

/ names, less those ig leaves out and (when wl is non-empty) limited to those wl matches
shown:{[ig;wl;names]
  if[0=count names;:names];
  k:not hidden[ig;names];
  if[count wl;k&:hidden[wl;names]];
  :names where k;
  };

/ should walk descend into namespace p given allowlist wl?
wantns:{[wl;p]
  if[0=count wl;:1b];
  if[first hidden[wl;enlist p];:1b];
  if[p~`.;:any not(first each string wl)in".\\"];
  :any under[string wl;p];
  };

/ ------------------------------------------------------------------ walking the process

/ is x a namespace? (a symbol-keyed dict whose first key is ` and first value is ::)
isns:{[x] :$[99h=type x;$[11h=type k:key x;$[(`)~first k;(::)~first value x;0b];0b];0b];};

/ is x a keyed table?
iskt:{[x] :$[99h=type x;98h=type key x;0b];};

/ is namespace dict d this module's own? Its saved states change on every capture
isself:{[d] :$[`id in key d;id~d`id;0b];};

/ one namespace's dict, or an empty one if it cannot be read
readns:{[n] :@[get;n;(0#`)!()];};

/ the members of namespace p, fully qualified: root vars stay bare (qsp), others are qualified (.Q.pf)
qualify:{[p;names] :$[p~`.;names;` sv/:p,/:names];};

/ the views defined in namespace p, fully qualified
viewsin:{[p] :qualify[p;@[system;"b ",string p;`symbol$()]];};

/ an error as a value
errorof:{[e] :`$"error: ",e;};

/ a view's definition string without evaluating it
viewdef:{[x] :@[-3!;x;errorof];};

/ what a view evaluates to, or the error it gives (only used when cfg`evalviews is 1b)
viewvalue:{[v] :@[get;$["."=first s:string v;v;`$"..",s];errorof];};

walk:{[ig;wl;p;d]
  / every watched, non-ignored namespace, variable and view below namespace p (dict d):
  / (namespaces;name!value;views). Filtering happens here so ignored/unwatched objects are
  / never evaluated, hashed, or held by reference
  d:(key[d]except`)#d;
  if[0=count d;:(`symbol$();(0#`)!();`symbol$())];
  nm:qualify[p;key d];
  v:value d;
  n:$[p~`.;count[v]#0b;isns each v];
  / exclude this module's own namespace
  k:where not n&@[n;where n;:;isself each v where n];
  nm:nm k;
  v:v k;
  n:n k;
  / split namespaces vs leaf members (vars & views)
  ni:where n;
  li:where not n;
  / filter sub-namespaces at capture time: skip ignored ones and ones irrelevant to wl
  subnm:nm ni;
  subv:v ni;
  if[count subnm;
    keepn:not hidden[ig;subnm];
    if[count wl;keepn&:wantns[wl]each subnm];
    subnm:subnm where keepn;
    subv:subv where keepn;
    ];
  / filter leaf vars/views at capture time before touching views or holding references
  lnm:nm li;
  lv:v li;
  if[count lnm;
    keepl:not hidden[ig;lnm];
    if[count wl;keepl&:hidden[wl;lnm]];
    lnm:lnm where keepl;
    lv:lv where keepl;
    ];
  / handle views among kept leaves: definition string by default, evaluated only if cfg`evalviews
  vw:viewsin p;
  if[count vw;
    vw:shown[ig;wl;vw];
    w:where lnm in vw;
    if[count w;
      lv[w]:$[cfg`evalviews;viewvalue each lnm w;viewdef each lv w];
      ];
    ];
  sub:.z.s[ig;wl]'[subnm;subv];
  / only record sub-namespaces that are themselves watched (not mere parent transit nodes)
  recns:$[count wl;subnm where hidden[wl;subnm];subnm];
  vars:(,/)[lnm!lv;sub@\:1];
  :(recns,raze sub@\:0;vars;vw,raze sub@\:2);
  };

/ system settings a capture records (not \S: the random seed moves on every ?)
syscmds:("c";"C";"d";"e";"g";"o";"p";"P";"s";"t";"T";"W";"z";"cd");

/ one system setting, or the error reading it gives
readsys:{[c] :@[system;c;errorof];};

/ every watched, non-ignored system setting a capture records, by its command (`\c`\P...)
sysnow:{[ig;wl]
  k:`$"\\",/:syscmds;
  if[cfg`capturememlimit;k,:`$"\\w"];
  k:shown[ig;wl;k];
  if[0=count k;:(0#`)!()];
  vals:{[nm] c:1_string nm;:$[c~"w";@[{system["w"]3};::;errorof];readsys c];}each k;
  :k!vals;
  };

/ configured environment variables (opt-in via cfg`captureenv)
envnow:{[ig]
  ev:cfg`captureenv;
  if[0=count ev;:(0#`)!()];
  nm:` sv/:`env,/:ev;
  keep:where not hidden[ig;nm];
  if[0=count keep;:(0#`)!()];
  :(nm keep)!getenv each ev keep;
  };

/ open IPC handles from .z.W (opt-in via cfg`capturehandles)
handlesnow:{[ig]
  if[not cfg`capturehandles;:(0#`)!()];
  hs:asc key .z.W;
  if[0=count hs;:(0#`)!()];
  nm:`$"handles.h",/:string hs;
  keep:where not hidden[ig;nm];
  if[0=count keep;:(0#`)!()];
  :(nm keep)!count[keep]#1b;
  };

/ ------------------------------------------------------------------ attributes, fingerprints & hybrid snapshots

attrs:{[x]
  / the attributes of x and of its parts, which ~ ignores: a list's own, each column of a table, a
  / dictionary's key and value
  t:type x;
  if[t=98h;:attr each value flip x];
  if[t=99h;:(attrs key x;attrs value x)];
  :attr x;
  };

/ the attributes of x, or ` if they cannot be read (a partitioned table keeps them on disk)
attrsof:{[x] :@[attrs;x;`];};

/ schema summary (col!typechar) for tables and keyed tables; () for non-tables
metaof:{[x]
  if[(98h=type x)|iskt x;:@[{exec c!t from meta x};x;`]];
  :();
  };

/ the serialised size of x, or null if it cannot be serialised
sizeof:{[x] :@[-22!;x;0N];};

/ is x a fingerprint record produced by fp?
isfp:{[x] :$[99h=type x;`type`count`attrs`size`md5`meta~key x;0b];};

fp:{[x;a]
  / structured fingerprint of value x with attributes a; holds no references to live values
  s:sizeof x;
  lim:cfg`hashlimit;
  h:$[(lim>0)&s within(0;lim);md5"c"$-8!x;0#0x00];
  :`type`count`attrs`size`md5`meta!(type x;@[count;x;0N];a;s;h;metaof x);
  };

getstate:{[]
  / the state of the process now, filtered by ignorelist and watchlist.
  / attributes are recorded separately because q applies them in place
  t0:.z.p;
  ig:ignorelist;
  wl:watchlist;
  top:` sv/:`,/:key`;
  / filter top-level namespaces before reading them
  top:top where not hidden[ig;top];
  if[count wl;top:top where wantns[wl]each top];
  w:walk[ig;wl]'[top;readns each top];
  topns:top except`.;
  if[count wl;topns:topns where hidden[wl;topns]];
  ns:topns,raze w@\:0;
  vars:(,/)[(0#`)!();w@\:1];
  :`ns`vars`attrs`views`sys`env`handles`fp`mode`fpvars`ts`dur!(
    ns;vars;attrsof each vars;raze w@\:2;sysnow[ig;wl];envnow[ig];handlesnow[ig];
    0b;`full;0#`;.z.p;.z.p-t0);
  };

fingerprint:{[s]
  / replace every value in state s with its fingerprint (zero references to live values)
  if[s`fp;:s];
  k:key s`vars;
  done:k in s`fpvars;
  nv:{[v;a;d] :$[d;v;fp[v;a]];}'[value s`vars;value s`attrs;done];
  s[`vars]:k!nv;
  s[`fp]:1b;
  s[`mode]:`fp;
  s[`fpvars]:k;
  :s;
  };

/ detach a compound value from live process references via round-trip serialisation
detach:{[x;a]
  if[0>type x;:x];
  :@[{-9!-8!x};x;{[x;a;e] :fp[x;a];}[x;a]];
  };

snapshot:{[s]
  / hybrid snapshot: keep small values (<= cfg`valuelimit) detached from live refs,
  / fingerprint large or unserialisable values. Ideal for config drift and production monitors
  if[`hybrid=s`mode;:s];
  if[s`fp;:s];
  k:key s`vars;
  if[0=count k;s[`mode]:`hybrid;:s];
  lim:cfg`valuelimit;
  done:k in s`fpvars;
  res:{[v;a;d;lim]
    if[d;:(1b;v)];
    sz:sizeof v;
    if[(lim>0)&sz within(0;lim);
      dv:detach[v;a];
      :(isfp dv;dv);
      ];
    :(1b;fp[v;a]);
    }'[value s`vars;value s`attrs;done;lim];
  fpflags:res@\:0;
  s[`vars]:k!(res@\:1);
  s[`fp]:0b;
  s[`mode]:`hybrid;
  s[`fpvars]:k where fpflags;
  :s;
  };

/ ------------------------------------------------------------------ saved states & retention

/ is s a valid state dict?
isstate:{[s]
  :$[99h=type s;`ns`vars`attrs`views`sys`env`handles`fp`mode`fpvars`ts`dur~key s;0b];
  };

/ the state when the module loaded, and the last two captures. \d and \e are left out of startup
/ because they hold different values while a module loads.
/ startup is a hybrid snapshot so loading the module never holds references to the process's
/ data: a full state here would make the next insert into every existing table copy it
startup:snapshot getstate[];
startup[`sys]:(`$("\\d";"\\e"))_startup`sys;
current:startup;
previous:startup;

/ what the next checkpoint compares against: the last saved capture, as current is, but with what
/ audit has logged since folded in (see absorb), so a checkpoint never logs a change twice. Always
/ hybrid or fingerprint: it holds no references to live data
cpbase:startup;

/ saved states by name, seeded with a generic null so values stay a general list
states:(1#`)!enlist(::);

/ signal unless sn is a symbol atom
isname:{[sn] if[-11h<>type sn;'"statename must be a symbol atom, `likethis"];};

/ enforce cfg`maxstates retention limit
trimstates:{[]
  lim:cfg`maxstates;
  if[null lim;:()];
  if[lim<1;:()];
  ks:1_key states;
  if[count[ks]>lim;
    drop:(count[ks]-lim)#ks;
    .z.m.states:drop _ states;
    ];
  };

keep:{[sn;s]
  / save state s under the name sn, make it the latest capture, and enforce retention
  .z.m.previous:current;
  .z.m.current:s;
  .z.m.cpbase:snapshot s;
  / re-insert at end if sn already exists so chronological order stays accurate
  .z.m.states:((enlist sn)_states),enlist[sn]!enlist s;
  trimstates[];
  };

/ capture the current state under the name sn
setstate:{[sn] isname sn;keep[sn;getstate[]];};

/ capture a fingerprint of the current state under the name sn: holds no references to values
setfingerprint:{[sn] isname sn;keep[sn;fingerprint getstate[]];};

/ capture a hybrid snapshot under the name sn: small values detached, large values fingerprinted
setsnapshot:{[sn] isname sn;keep[sn;snapshot getstate[]];};

addstate:{[sn;s]
  / save a state taken elsewhere under the name sn: loaded from disk, or fetched over IPC
  isname sn;
  if[not isstate s;'"not a state: use getstate, snapshot or fingerprint"];
  keep[sn;s];
  };

/ names of all saved states, oldest first
statenames:{[] :1_key states;};

/ metadata table for all saved states
snapshots:{[]
  ks:statenames[];
  if[0=count ks;:([]name:`symbol$();ts:`timestamp$();mode:`symbol$();nvars:`long$();nns:`long$();dur:`timespan$())];
  sts:states ks;
  :([]name:ks;ts:sts@\:`ts;mode:sts@\:`mode;
    nvars:count each sts@\:`vars;nns:count each sts@\:`ns;dur:sts@\:`dur);
  };

/ signal unless every name in sns is a saved state
known:{[sns] sns:(),sns;if[not all sns in statenames[];'"no saved state: ",", "sv string sns except statenames[]];};

dropstate:{[sn]
  / forget a saved state
  known sn;
  .z.m.states:(enlist sn)_states;
  };

/ ------------------------------------------------------------------ reports

/ the namespace a fully qualified name lives in: .Q.pf -> .Q, .m.di.0qsp.f -> .m.di.0qsp, qsp -> ., .m -> .
nsof:{[x] :$["."<>first s:string x;`.;0=i:last ss[s;"."];`.;`$i#s];};

nsreport:{[ig;wl;b4;aftr]
  / one `ns row per namespace that appeared or disappeared
  b4:shown[ig;wl;b4];
  aftr:shown[ig;wl;aftr];
  removed:b4 except aftr;
  added:aftr except b4;
  names:removed,added;
  n:count names;
  if[0=n;:([]ns:`symbol$();name:`symbol$();kind:`symbol$();change:`symbol$();before:();after:())];
  :([]ns:nsof each names;name:names;kind:n#`ns;change:raze(count each(removed;added))#'`removed`added;
    before:n#enlist(::);after:n#enlist(::));
  };

varreport:{[ig;wl;b4;aftr]
  / one `var or `view row per variable or view that appeared, disappeared or differs.
  / handles any mix of full, hybrid and fingerprint states seamlessly
  b:b4`vars;
  a:aftr`vars;
  b:shown[ig;wl;key b]#b;
  a:shown[ig;wl;key a]#a;
  removed:key[b]except key a;
  added:key[a]except key b;
  common:key[b]inter key a;
  bfpv:b4`fpvars;
  afpv:aftr`fpvars;
  / for common vars where either side is a fingerprint, compare both sides as fingerprints
  bvals:1_(enlist(::)),b common;
  avals:1_(enlist(::)),a common;
  $[count common;[
    bf:common in bfpv;
    af:common in afpv;
    needfp:where bf|af;
    if[count needfp;
      / convert non-fp side to fp for accurate comparison
      tofpb:needfp where not bf needfp;
      tofpa:needfp where not af needfp;
      if[count tofpb;bvals[tofpb]:fp'[bvals tofpb;b4[`attrs;common tofpb]]];
      if[count tofpa;avals[tofpa]:fp'[avals tofpa;aftr[`attrs;common tofpa]]];
      ];
    same:bvals~'avals;
    rawi:where not bf|af;
    if[count rawi;same[rawi]&:b4[`attrs;common rawi]~'aftr[`attrs;common rawi]];
    ci:where not same;
    changed:common ci;
    cbvals:bvals ci;
    cavals:avals ci;
    ];
    [changed:0#`;cbvals:();cavals:()]];
  names:removed,added,changed;
  if[0=count names;:([]ns:`symbol$();name:`symbol$();kind:`symbol$();change:`symbol$();before:();after:())];
  kind:`var`view names in b4[`views],aftr`views;
  / build before/after lists preserving general-list typing
  none:enlist(::);
  bcol:1_none,$[count removed;b removed;()],(count[added]#none),cbvals;
  acol:1_none,(count[removed]#none),$[count added;a added;()],cavals;
  :([]ns:nsof each names;name:names;kind:kind;change:raze(count each(removed;added;changed))#'`removed`added`changed;
    before:bcol;after:acol);
  };

sysreport:{[ig;wl;b;a]
  / one `sys row per system setting that differs
  k:shown[ig;wl;key[a]inter key b];
  k:k where not b[k]~'a k;
  n:count k;
  if[0=n;:([]ns:`symbol$();name:`symbol$();kind:`symbol$();change:`symbol$();before:();after:())];
  :([]ns:n#`$"\\";name:k;kind:n#`sys;change:n#`changed;before:b k;after:a k);
  };

kvreport:{[ig;nsname;kindname;b;a]
  / diff helper for env and handle dicts
  b:shown[ig;0#`;key b]#b;
  a:shown[ig;0#`;key a]#a;
  removed:key[b]except key a;
  added:key[a]except key b;
  common:key[b]inter key a;
  changed:common where not b[common]~'a common;
  names:removed,added,changed;
  n:count names;
  if[0=n;:([]ns:`symbol$();name:`symbol$();kind:`symbol$();change:`symbol$();before:();after:())];
  none:enlist[`]!enlist(::);
  :([]ns:n#nsname;name:names;kind:n#kindname;change:raze(count each(removed;added;changed))#'`removed`added`changed;
    before:(none,b)names;after:(none,a)names);
  };

diff:{[b4;aftr]
  / what changed from state b4 to state aftr, one row per change.
  / kind is `ns, `var, `view, `sys, `env or `handle
  ig:ignorelist;
  wl:watchlist;
  r:nsreport[ig;wl;b4`ns;aftr`ns],
    varreport[ig;wl;b4;aftr],
    sysreport[ig;wl;b4`sys;aftr`sys],
    kvreport[ig;`env;`env;b4`env;aftr`env],
    kvreport[ig;`handles;`handle;b4`handles;aftr`handles];
  :`ns`kind`name xasc r;
  };

comparestate:{[s1;s2]
  / what changed between two saved states
  if[not(1#-11h)~distinct type each(s1;s2);'"statenames must be symbol atoms, `likethis"];
  known(s1;s2);
  :diff[states s1;states s2];
  };

/ what changed between the last two captures
lastchanges:{[] :diff[previous;current];};

/ what changed since the last capture, without capturing
sincelast:{[] :diff[current;getstate[]];};

/ what changed since the module loaded
sincestartup:{[] :diff[startup;getstate[]];};

around:{[f;args]
  / apply f to the list args, trapping errors so partial side effects are still reported.
  / returns `result`error`changes. cfg`aroundmode sets the capture: a full one holds references, so a
  / large table f writes to is copied first; `hybrid does not, but misses some changes to large values
  m:cfg`aroundmode;
  b:capturemode m;
  res:.[{(1b;x . y)};(f;args);{(0b;x)}];
  c:diff[b;capturemode m];
  :$[res 0;`result`error`changes!(res 1;"";c);`result`error`changes!(::;res 1;c)];
  };

summary:{[rpt]
  / one row per namespace of a report, counting each kind of change
  :select nsadded:sum(kind=`ns)&change=`added,nsremoved:sum(kind=`ns)&change=`removed,
    added:sum(kind<>`ns)&change=`added,changed:sum(kind<>`ns)&change=`changed,
    removed:sum(kind<>`ns)&change=`removed by ns from rpt;
  };

collapse:{[rpt]
  / a report with each namespace that appeared or disappeared folded to its one `ns row
  :select from rpt where not ns in exec name from rpt where kind=`ns;
  };

/ ------------------------------------------------------------------ structured diffs & explain

/ truncate string s to at most n characters
trunc:{[n;s] :$[n<count s;((n-3)#s),"...";s];};

/ x as text, in full: -3! cuts its output at the console width (\c), so widen that while it
/ runs and put it back. A lambda gives its source as written, line breaks included
wideshow:{[x]
  if[100h=type x;:@[{last value x};x;{[x;e] :-3!x;}[x]]];
  c:system"c";
  if[c[1]>=2000;:@[-3!;x;{"<unprintable>"}]];
  system"c ",string[c 0]," 2000";
  r:@[-3!;x;{"<unprintable>"}];
  system"c "," "sv string c;
  :r;
  };

/ readable string for any q value, at most n characters (beyond 60, shown in full first)
fmtn:{[n;x]
  if[(::)~x;:""];
  if[isfp x;:"fp(type=",string[x`type],"h, count=",string[x`count],", size=",string[x`size],")"];
  :trunc[n;$[n>60;wideshow x;@[-3!;x;{"<unprintable>"}]]];
  };

/ compact readable string for any q value
fmtval:fmtn[60];

/ concise shape description for an added or removed value
describe:{[x]
  if[isfp x;
    if[99h=type x`meta;:"table (",string[x`count]," rows, ",string[count x`meta]," cols)"];
    :"type ",string[x`type],"h (count=",string[x`count],", size=",string[x`size],")";
    ];
  t:type x;
  if[t=98h;:"table (",string[count x]," rows, ",string[count cols x]," cols)"];
  if[iskt x;:"keyed table (",string[count x]," rows, ",string[count cols x]," cols)"];
  if[t=99h;:"dict (",string[count x]," keys)"];
  if[t within(100;112);:"fn ",trunc[50;@[-3!;x;{"<fn>"}]]];
  if[t<0;:fmtval x];
  if[t=10h;:fmtval x];
  :"list[",string[t],"h] (count=",string[count x],")";
  };

/ key-level diff table for two plain dictionaries
dictdiff:{[d1;d2]
  if[not(99h=type d1)&(99h=type d2);'"dictdiff expects two dictionaries"];
  k1:key d1;k2:key d2;
  rem:k1 except k2;
  add:k2 except k1;
  com:k1 inter k2;
  chg:com where not d1[com]~'d2 com;
  ks:rem,add,chg;
  if[0=count ks;:([]keycol:();change:`symbol$();before:();after:())];
  none:enlist(::);
  bcol:$[count rem;d1 rem;()],(count[add]#none),$[count chg;d1 chg;()];
  acol:(count[rem]#none),$[count add;d2 add;()],$[count chg;d2 chg;()];
  :([]keycol:ks;change:raze(count each(rem;add;chg))#'`removed`added`changed;before:bcol;after:acol);
  };

/ human-readable diff between two plain dictionaries
dictdiffstr:{[d1;d2]
  k1:key d1;k2:key d2;
  rem:k1 except k2;
  add:k2 except k1;
  com:k1 inter k2;
  chg:com where not d1[com]~'d2 com;
  parts:();
  if[count add;parts,:enlist"+[",(", "sv string add),"]"];
  if[count rem;parts,:enlist"-[",(", "sv string rem),"]"];
  if[count chg;
    cstr:$[3>=count chg;
      ", "sv{[k;v1;v2] :string[k],": ",fmtval[v1]," -> ",fmtval[v2];}'[chg;d1 chg;d2 chg];
      ", "sv string chg];
    parts,:enlist"~[",cstr,"]";
    ];
  :$[count parts;"keys "," "sv parts;"dict attrs changed"];
  };

/ human-readable schema diff between two col!typechar dicts
schemadiff:{[m1;m2]
  if[not(99h=type m1)&(99h=type m2);:()];
  c1:key m1;c2:key m2;
  add:c2 except c1;
  rem:c1 except c2;
  com:c1 inter c2;
  ret:com where not m1[com]=m2 com;
  parts:();
  if[count add;parts,:enlist"cols +[",(", "sv string add),"]"];
  if[count rem;parts,:enlist"cols -[",(", "sv string rem),"]"];
  if[count ret;parts,:enlist"cols ~[",(", "sv{[c;t1;t2] :string[c],":",t1,"->",t2;}'[ret;m1 ret;m2 ret]),"]"];
  :parts;
  };

/ human-readable diff between two tables or keyed tables
tbldiff:{[t1;t2]
  parts:();
  n1:count t1;n2:count t2;
  if[n1<>n2;d:n2-n1;parts,:enlist"rows: ",string[n1]," -> ",string[n2]," (",$[d>0;"+";""],string[d],")"];
  parts,:schemadiff[metaof t1;metaof t2];
  if[not attrsof[t1]~attrsof t2;parts,:enlist"attrs changed"];
  if[0=count parts;parts,:enlist"values changed"];
  :", "sv parts;
  };

/ human-readable diff between two functions
fndiff:{[f1;f2]
  s1:@[-3!;f1;{""}];
  s2:@[-3!;f2;{""}];
  if[s1~s2;:"fn changed"];
  l1:"\n"vs s1;
  l2:"\n"vs s2;
  if[(1=count l1)&1=count l2;:trunc[55;s1]," -> ",trunc[55;s2]];
  rem:l1 except l2;
  add:l2 except l1;
  parts:();
  if[count rem;parts,:enlist"- ",trunc[45;first rem],$[1<count rem;" (+",string[count[rem]-1]," lines)";""]];
  if[count add;parts,:enlist"+ ",trunc[45;first add],$[1<count add;" (+",string[count[add]-1]," lines)";""]];
  :$[count parts;" | "sv parts;"fn changed"];
  };

/ human-readable diff between two fingerprint records
fpdiff:{[b;a]
  if[b[`type]<>a`type;:"type ",string[b`type],"h -> ",string[a`type],"h"];
  parts:();
  if[b[`count]<>a`count;
    d:a[`count]-b`count;
    lbl:$[99h=type a`meta;"rows";"count"];
    parts,:enlist lbl,": ",string[b`count]," -> ",string[a`count]," (",$[d>0;"+";""],string[d],")";
    ];
  parts,:schemadiff[b`meta;a`meta];
  if[not b[`attrs]~a`attrs;parts,:enlist"attrs changed"];
  if[(b[`size]<>a`size)&0=count parts;parts,:enlist"size: ",string[b`size]," -> ",string[a`size]];
  if[(not b[`md5]~a`md5)&0=count parts;parts,:enlist"content changed (md5)"];
  if[0=count parts;parts,:enlist"changed"];
  :", "sv parts;
  };

/ one human-readable explanation string for a single report row
explainrow:{[kind;change;b;a]
  if[kind=`ns;:"namespace ",string change];
  if[kind=`handle;:$[change=`added;"handle opened";"handle closed"]];
  if[kind in`sys`env;
    if[change=`added;:"set to ",fmtval a];
    if[change=`removed;:"unset (was ",fmtval[b],")"];
    :fmtval[b]," -> ",fmtval a;
    ];
  if[kind=`view;
    if[change=`added;:"view ",$[10h=type a;trunc[60;a];fmtval a]];
    if[change=`removed;:"removed view ",$[10h=type b;trunc[60;b];fmtval b]];
    :$[(10h=type b)&10h=type a;trunc[55;b]," -> ",trunc[55;a];fmtval[b]," -> ",fmtval a];
    ];
  / kind = `var
  if[change=`added;:"added ",describe a];
  if[change=`removed;:"removed ",describe b];
  if[isfp[b]&isfp a;:fpdiff[b;a]];
  if[(type[b]within 100 112)&type[a]within 100 112;:fndiff[b;a]];
  if[((98h=type b)&98h=type a)|(iskt[b]&iskt a);:tbldiff[b;a]];
  if[(99h=type b)&(99h=type a)&(not iskt b)&(not iskt a)&(not isfp b)&not isfp a;:dictdiffstr[b;a]];
  if[b~a;:"attrs changed"];
  if[type[b]<>type a;:"type ",string[type b],"h -> ",string[type a],"h (",fmtval[b]," -> ",fmtval[a],")"];
  :fmtval[b]," -> ",fmtval a;
  };

explain:{[rpt]
  / add a human-readable `detail` column to any report
  if[0=count rpt;:update detail:() from rpt];
  d:{[k;c;b;a] :@[explainrow[k;c;b];a;{"changed"}];}'[rpt`kind;rpt`change;rpt`before;rpt`after];
  :update detail:d from rpt;
  };

/ ------------------------------------------------------------------ checkpoints, changelog & history over time

emptycl:{[]
  :([]ts:`timestamp$();snap:`symbol$();user:`symbol$();handle:`int$();query:();
    ns:`symbol$();name:`symbol$();kind:`symbol$();change:`symbol$();
    before:();after:();detail:());
  };

cl:emptycl[];

changelog:{[] :cl;};

clearchangelog:{[] .z.m.cl:emptycl[];:cl;};

/ a value as the changelog keeps it: small values detached, large ones fingerprinted, so the log
/ never holds references to live data however the change was captured
lite:{[x]
  if[(0>type x)|(::)~x;:x];
  if[isfp x;:x];
  a:attrsof x;
  lim:cfg`valuelimit;
  :$[(lim>0)&sizeof[x]within(0;lim);detach[x;a];fp[x;a]];
  };

/ an IPC query as a short string. A functional query on a q built-in such as (set;`x;1) shows the
/ built-in by name rather than as its k source
querystr:{[q]
  if[10h=type q;:trunc[120;q]];
  if[(::)~q;:""];
  if[(0h=type q)&0<count q;
    nm:@[{.q?first x};q;`];
    if[not null nm;:trunc[120;"(",(";"sv enlist[string nm],.Q.s1 each 1_q),")"]];
    ];
  :trunc[120;@[.Q.s1;q;{""}]];
  };

recordlog:{[sn;rpt;usr;hdl;qry]
  if[0=count rpt;:emptycl[]];
  er:explain rpt;
  n:count er;
  qstr:querystr qry;
  rows:([]ts:n#.z.p;snap:n#sn;user:n#usr;handle:n#`int$hdl;query:n#enlist qstr;
    ns:er`ns;name:er`name;kind:er`kind;change:er`change;
    before:lite each er`before;after:lite each er`after;detail:er`detail);
  .z.m.cl:cl,rows;
  lim:cfg`maxhistory;
  if[(not null lim)&(lim>0)&count[cl]>lim;.z.m.cl:(neg lim)#cl];
  :rows;
  };

/ capture a state in a given mode (`full`hybrid`fp)
capturemode:{[m]
  s:getstate[];
  if[m=`fp;s:fingerprint s];
  if[m=`hybrid;s:snapshot s];
  :s;
  };

/ single-pass checkpoint: capture once, diff against the last capture (less what audit has logged
/ since), save under sn, append to changelog, return diff
docheckpoint:{[m;sn]
  isname sn;
  s:capturemode m;
  r:diff[cpbase;s];
  keep[sn;s];
  if[count r;recordlog[sn;r;.z.u;.z.w;::]];
  :r;
  };

/ one dict of a state (sys, env or handles) with the report's rows of kind k taken from state aftr
absorbkv:{[b;aftr;rpt;k;f]
  r:select name,change from rpt where kind=k;
  if[0=count r;:b];
  here:exec name from r where change<>`removed;
  d:(exec name from r where change=`removed)_b f;
  if[count here;d,:here#aftr f];
  b[f]:d;
  :b;
  };

absorb:{[rpt;aftr]
  / fold the changes in report rpt, as state aftr has them, into the checkpoint baseline: audit has
  / logged them, so the next checkpoint must not log them again. Changes made any other way (a
  / timer, the console) are not in rpt, so the next checkpoint still logs them
  b:cpbase;
  nr:select name,change from rpt where kind=`ns;
  if[count nr;b[`ns]:(b[`ns]except exec name from nr where change=`removed),exec name from nr where change=`added];
  vr:select name,change from rpt where kind in`var`view;
  gone:exec name from vr where change=`removed;
  here:exec name from vr where change<>`removed;
  if[count gone;
    b[`vars]:gone _ b`vars;
    b[`attrs]:gone _ b`attrs;
    b[`fpvars]:b[`fpvars]except gone;
    b[`views]:b[`views]except gone;
    ];
  if[count here;
    v:lite each aftr[`vars]here;
    b[`vars],:here!v;
    b[`attrs],:here!aftr[`attrs]here;
    b[`fpvars]:distinct(b[`fpvars]except here),here where isfp each v;
    b[`views]:distinct(b[`views]except here),here inter aftr`views;
    ];
  b:absorbkv[b;aftr;rpt;`sys;`sys];
  b:absorbkv[b;aftr;rpt;`env;`env];
  b:absorbkv[b;aftr;rpt;`handle;`handles];
  .z.m.cpbase:b;
  };

checkpoint:{[sn] :docheckpoint[`full;sn];};
checkpointfp:{[sn] :docheckpoint[`fp;sn];};
checkpointsnap:{[sn] :docheckpoint[`hybrid;sn];};

history:{[target]
  / timeline of changes across all saved states (optionally filtered to a name or namespace).
  / pass (::) or ` for the full timeline across every saved state
  ks:statenames[];
  empty:([]ts:`timestamp$();snap:`symbol$();ns:`symbol$();name:`symbol$();kind:`symbol$();
    change:`symbol$();before:();after:();detail:());
  if[2>count ks;:empty];
  pairs:flip(-1_ks;1_ks);
  allrows:raze{[p]
    s1:states p 0;s2:states p 1;
    r:explain diff[s1;s2];
    if[0=count r;:()];
    n:count r;
    :update ts:n#s2`ts,snap:n#p 1 from r;
    }each pairs;
  if[0=count allrows;:empty];
  res:select ts,snap,ns,name,kind,change,before,after,detail from allrows;
  if[((::)~target)|(`~target)|(0=count target);:res];
  t:(),target;
  :res where hidden[t;res`name];
  };

/ ------------------------------------------------------------------ IPC attribution hooks (.z.pg / .z.ps)

/ the handlers audit can wrap. pg and ps fall back to value, as q does when they are not set; the
/ others have no default, so they are only wrapped when the process already defines them
audithandlers:`pg`ps`ph`pp`ws;

/ what audit has wrapped: original handlers, whether each existed, the wrappers it installed
noaudit:{[] :`active`orig`has`wrap`mode`onchange!(0#`;(0#`)!();(0#`)!0#0b;(0#`)!();`hybrid;::);};
auditstate:noaudit[];

auditing:{[] :auditstate`active;};

/ diff a capture taken before a query against now, and log any change with who made it
auditlog:{[h;b;q]
  a:capturemode auditstate`mode;
  r:diff[b;a];
  if[0=count r;:()];
  rows:recordlog[`$"ipc.",string h;r;.z.u;.z.w;q];
  absorb[r;a];
  cb:auditstate`onchange;
  if[not(::)~cb;@[cb;rows;{[e] -2"di.state audit: onchange failed: ",e;}]];
  };

auditwrap:{[h;orig;q]
  / run the original handler between two captures. Auditing never changes what the query gives:
  / if a capture or the log fails (as writing globals does with multithreaded input) the query
  / still runs and the failure goes to stderr
  b:@[capturemode;auditstate`mode;{[e] -2"di.state audit: capture failed: ",e;:(::);}];
  res:.[{(1b;x y)};(orig;q);{(0b;x)}];
  if[not(::)~b;@[auditlog[h;b];q;{[e] -2"di.state audit: log failed: ",e;}]];
  if[not res 0;'res 1];
  :res 1;
  };

audit:{[opts]
  / wrap .z.pg, .z.ps and optionally .z.ph, .z.pp, .z.ws to log state mutations with user (.z.u),
  / handle (.z.w), and query
  hs:`pg`ps;
  m:auditstate`mode;
  cb:auditstate`onchange;
  if[not(::)~opts;
    $[99h=type opts;[
      if[`handlers in key opts;hs:(),opts`handlers];
      if[`mode in key opts;m:opts`mode];
      if[`onchange in key opts;cb:opts`onchange];
      ];
      hs:(),opts];
    ];
  if[not all hs in audithandlers;'"audit handlers must be from `pg`ps`ph`pp`ws"];
  if[not m in`full`hybrid`fp;'"audit mode must be `full, `hybrid or `fp"];
  nodef:hs where(hs in`ph`pp`ws)&not hs in key .z;
  if[count nodef;'"no handler to audit: .z.",", .z."sv string nodef];
  .z.m.auditstate[`mode]:m;
  .z.m.auditstate[`onchange]:cb;
  {[h]
    if[h in auditstate`active;:()];
    ex:h in key .z;
    orig:$[ex;get` sv`.z,h;value];
    w:auditwrap[h;orig];
    .z.m.auditstate[`has;h]:ex;
    .z.m.auditstate[`orig;h]:orig;
    .z.m.auditstate[`wrap;h]:w;
    .z.m.auditstate[`active]:distinct auditstate[`active],h;
    (` sv`.z,h)set w;
    }each hs;
  :auditing[];
  };

unaudit:{[]
  / restore the handlers audit wrapped. A handler something else has replaced since is left as it
  / is: restoring the original would undo that change
  {[h]
    nm:` sv`.z,h;
    if[not auditstate[`wrap;h]~@[get;nm;::];
      -2"di.state unaudit: .z.",string[h]," was replaced or removed after audit; left as it is";
      :()];
    $[auditstate[`has;h];
      nm set auditstate[`orig;h];
      @[![`.z;();0b;];enlist h;{}]];
    }each auditstate`active;
  .z.m.auditstate:noaudit[];
  :auditing[];
  };

/ ------------------------------------------------------------------ persistence & export

tohsym:{[p] :$[10h=type p;hsym`$p;$[":"=first string p;p;hsym p]];};

savestate:{[path;x]
  / save a state (by saved name or state dict) to disk. Full states are converted to hybrid first
  s:$[isstate x;x;
    -11h=type x;[known x;states x];
    '"savestate expects a saved statename or state dict"];
  if[`full=s`mode;s:snapshot s];
  p:tohsym path;
  p set s;
  :p;
  };

loadstate:{[path;sn]
  / load a saved state from disk and register it under sn
  isname sn;
  s:get tohsym path;
  addstate[sn;s];
  :states sn;
  };

/ stringify complex columns of a report or changelog for JSON/CSV export, values at most n characters
flatreport:{[n;rpt]
  if[not`detail in cols rpt;rpt:explain rpt];
  if[0=count rpt;:rpt];
  b:fmtn[n]each rpt`before;
  a:fmtn[n]each rpt`after;
  r:update before:b,after:a from rpt;
  if[`ts in cols r;t:string each r`ts;r:update ts:t from r];
  :r;
  };

/ JSON keeps values whole (up to 4000 characters, functions with their line breaks), for tools
/ such as viewer/index.html that show before and after side by side
tojson:{[rpt] :.j.j flatreport[4000;rpt];};

/ CSV keeps values to one short line each
tocsv:{[rpt] :csv 0:flatreport[60;rpt];};

export:([
  / capture
  setstate;setfingerprint;setsnapshot;addstate;statenames;snapshots;dropstate;
  getstate;fingerprint;snapshot;
  / checkpoints & history over time
  checkpoint;checkpointfp;checkpointsnap;history;changelog;clearchangelog;
  / report & explain
  comparestate;diff;lastchanges;sincelast;sincestartup;around;
  summary;collapse;explain;dictdiff;
  / filter (capture-time & report-time)
  ignore;unignore;ignored;watch;unwatch;watched;
  / production observability & persistence
  audit;unaudit;auditing;savestate;loadstate;tojson;tocsv;
  / config & meta
  config;configure;version]);
