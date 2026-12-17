/ di.html - websocket pub/sub, json formatting and page serving for browser front ends; see html.md

/ --- state ----------------------------------------------------------------------------------

/ tables registered for pub/sub
t:`symbol$();
/ subscribers per table: a list of (handle;syms)
w:()!();
/ per table, applied to (`upd;table;data) before sending
modifier:()!();
/ functions a browser may call by name
allowed:(`symbol$())!();
/ handlers are registered once
registered:0b;
/ host a page connects back to, set by init
host:`;

/ --- pub/sub: TorQ's u.q variant ------------------------------------------------------------

/ register tables for pub/sub; can be called more than once
addtables:{[x]
  new:(x,:()) except t;
  .z.m.t:t,new;
  .z.m.w:w,new!(count new)#enlist ();
  .z.m.modifier:modifier,new!(count new)#{[x] -8!.j.j updformat["upd";`tablename`tabledata!(x 1;x 2)]};
  };

/ remove handle h from table x's subscribers
del:{[x;h] .z.m.w[x]:w[x] where not h=w[x][;0];};

/ remove handle h from every table, on close
close:{[h] del[;h] each t;};

/ every page gets all data
sel:{[x;y] x};

/ send data x of table tn to its subscribers
pub:{[tn;x]
  {[tn;x;s] if[count x:sel[x]s 1;(neg first s) modifier[tn]@(`upd;tn;x)]}[tn;x] each w tn;
  };

/ add the caller as a subscriber to table x; returns the table name and a keyed table's rows, an unkeyed
/ table's empty schema, or () for a name that is no root table
add:{[x;y]
  .z.m.w[x],:enlist(.z.w;y);
  v:@[get;x;{[e] ()}];
  if[99h=type v;:(x;sel[v]y)];
  if[not 98h=type v;:(x;())];
  :(x;$[`sym in cols v;@[0#v;`sym;`g#];0#v]);
  };

/ subscribe the caller to table x (` for all) for syms y
sub:{[x;y]
  if[x~`;:sub[;y] each t];
  if[not x in t;'x];
  del[x;.z.w];
  :add[x;y];
  };

/ subscribe the caller to every row of table x, returning nothing
wssub:{[x] sub[x;`];};

/ --- json formatting -------------------------------------------------------------------------

/ ISO 8601 strings, as javascript Date parses
jstsiso8601:{[x] {("-" sv "." vs string `date$x),"T",string[`second$x],"Z"} each x};
/ milliseconds since 1970 from timestamps or dates
jstsfromts:{[x] 946684800000j+(`long$`timestamp$x) div 1000000};
/ milliseconds since midnight from times, minutes and seconds
jstsfromt:{[x] "j"$"t"$x};
/ months as milliseconds since 1970
jstsfromm:{[x] jstsfromts `date$x};

/ converter per column type; other types pass through
typemap:12 13 14 15 16 17 18 19h!(jstsiso8601;jstsfromm;jstsfromts;jstsiso8601;jstsfromt;jstsfromt;jstsfromt;jstsfromt);

/ format the columns of table x that javascript needs converted
jsformat:{[x]
  k:cols x;
  x:flip 0!x;
  :flip k!{[f;c] $[null f;c;f c]}'[typemap type each value x;value x];
  };

/ a named message with each table in d formatted
dataformat:{[n;d] `name`data!(n;jsformat each d)};
updformat:{[n;d] `name`data!(n;(key d)!(d`tablename;jsformat d`tabledata))};

/ --- browser calls ---------------------------------------------------------------------------

/ allow a browser to call function f as name n
allow:{[n;f]
  if[not 100h<=type f;'"di.html: allow: not a function: ",string n];
  .z.m.allowed[n]:f;
  };

/ call the allowed function named by x`func with the remaining values as arguments
execdict:{[x]
  if[not `func in key x;'"no func in dictionary"];
  if[not (n:`$x`func) in key allowed;'"function not allowed: ",string n];
  :$[1=count x;allowed[n][];allowed[n] . value `func _ x];
  };

/ execdict, logging and signalling a failure
evaluate:{[x]
  :@[execdict;x;{[x;e] .z.m.log[`error][`html;m:"failed to execute ",(-3!x)," : ",e];'m}[x]];
  };

/ .z.ws: a serialised json request in, a serialised json reply out
wshandler:{[x] neg[.z.w] -8!.j.j evaluate .j.k -9!x;};

/ --- pages -----------------------------------------------------------------------------------

/ replace each key of y in string x with its value
replace:{[x;y] (ssr/)[x;string key y;value y]};

/ the file x under .h.HOME as a string
readpage:{[x]
  :$[count r:@[read1;`$":",p:.h.HOME,"/",x;""];"c"$r;p,": not found"];
  };

/ page x with MYKDBSERVER and MYKDBPORT replaced by this process's host and port
readpagereplaceHP:{[x]
  :replace[readpage x;`MYKDBSERVER`MYKDBPORT!("\"",(string host),"\"";string system"p")];
  };

/ --- init ------------------------------------------------------------------------------------

/ host name of ip address a, or the address if it has none
ipa:{[a] $[`~r:.Q.host a;`$"." sv string "i"$0x0 vs a;r]};

init:{[config;deps]
  if[not 99h=type deps;'"di.html: deps must be a dict with `log`handlers keys"];
  if[not `log in key deps;'"di.html: log dependency is required - see di.util.log"];
  if[not `handlers in key deps;'"di.html: handlers dependency is required - see di.torq.handlers"];
  .z.m.log:deps`log;
  if[`home in key config;.h.HOME:config`home];
  .h.tx[`non]:{enlist x};
  .h.ty[`non]:"text/html";
  / this process's address outside any callback, as TorQ read it at load
  .z.m.host:ipa .z.a;
  if[registered;:()];
  / another owner of .z.ws (di.permissions refuses websockets) leaves pages without their websocket
  if[count o:exec name from (deps[`handlers]`list)[`.z.ws] where phase=`exec;
    :.z.m.log[`warn][`html;"websocket requests are off: .z.ws is owned by ",(", " sv string o)]];
  .z.m.registered:1b;
  register:deps[`handlers]`register;
  register[`.z.ws;`exec;`html;0j;wshandler];
  register[`.z.wc;`;`html;0j;close];
  register[`.z.pc;`;`html;0j;close];
  .z.m.log[`info][`html;"initialised, .h.HOME=",.h.HOME];
  };
