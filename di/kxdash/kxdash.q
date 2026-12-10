/ di.kxdash - a .z.ps pre hook catches a dashboard query, .kxdash.dashexec dispatches it through the gateway, and a
/ reply formatter turns the result into the message KX Dashboards expects

/ ============================================================
/ module state
/ ============================================================

/ set once init has wired the hooks, so a second init registers nothing
registered:0b;

/ ids of the dashboard query being run, `h`o`w`r`limit: pre sets it on every async message and dashexec takes it
params:();

/ first item of a dashexec postback; reserved, as a reply whose postback starts with it is formatted for Dashboards
tag:`.kxdash.tag;

/ ============================================================
/ internals
/ ============================================================

readmsg:{[x]
  / a dashboard query as `h`o`w`r`limit`q (handle, ids, row limit and query string), or () for any other message;
  / only a query string that calls .kxdash.dashexec is caught, so anything else in the dashboard format runs plainly
  if[not (0h=type x) and 100h=type first x;:()];
  if[not (`f`w`r`x`u~first 1_ value first x) and (-3!x[4;1]) like "*.kxdash.dashexec*";:()];
  :`h`o`w`r`limit`q!(.z.w;last value x 1;x 2;x 3;x[4;0];x[4;1]);
  };

pre:{[x]
  / .z.ps pre hook: a dashboard query becomes its query string, with its ids kept for dashexec; other messages pass;
  / readmsg is trapped, so a message it cannot read passes too
  p:@[readmsg;x;()];
  .z.m.params:$[count p;`q _ p;()];
  if[not count p;:x];
  .z.m.loginfo[`kxdash;"dashboard query w=",(-3!p`w),", r=",(-3!p`r),", limit=",(-3!p`limit),": ",-3!p`q];
  :p`q;
  };

dashexec:{[q;s;j]
  / .kxdash.dashexec: run q on servertypes s, joined with j, through the gateway; the reply goes to the dashboard
  p:.z.m.params;
  .z.m.params:();
  if[not $[99h=type p;.z.w~p`h;0b];'"di.kxdash: dashexec only runs from a dashboard query"];
  .z.m.asyncexecjpt[q;s;j;(tag;`h _ p);0Wn];
  };

dashreply:{[status;r]
  / the Dashboards message for a tagged reply: rcv_msg with the result cut to the row limit, or snd_err
  p:r 1;
  d:r 3;
  if[not status;:(`.dash.snd_err;p`w;p`r;d)];
  :(`.dash.rcv_msg;p`w;p`o;p`r;$[0>type d;d;null p`limit;d;p[`limit] sublist d]);
  };

formatreply:{[status;sync;r]
  / di.asyncdispatch formatresponse: an async reply to a dashexec postback, (tag;ids;query;result), becomes a
  / Dashboards message, left unchanged if that fails; anything else is formatted as asyncdispatch's default
  if[(not sync) and (0h=type r) and (4=count r) and tag~first r;:@[dashreply status;r;r]];
  :$[not[status]and sync;'r;r];
  };

wire:{[setfmt]
  / install the reply formatter, publish the root entry points and register the .z.ps hooks
  setfmt formatreply;
  set[`.kxdash.dashexec;dashexec];
  / KX Dashboards expects .api.getFunctions on the process; an existing one is kept
  set[`.api.getFunctions;@[value;`.api.getFunctions;{{:()}}]];
  / a pre needs an exec owner; without one, own .z.ps with value, as KDB-X does
  if[not `exec in (.z.m.handlerlist`.z.ps)`phase;.z.m.register[`.z.ps;`exec;`kxdashdefault;0;value]];
  .z.m.register[`.z.ps;`pre;`kxdash;0;pre];
  };

/ ============================================================
/ public api
/ ============================================================

init:{[deps]
  / validate deps, then wire the hooks once; every dep is required
  / deps - `log`handlers`asyncexecjpt`setformatresponse!(logdict;handlersdict;asyncexecjptfn;setformatresponsefn)
  if[99h<>type deps;'"di.kxdash: deps must be a dict with `log`handlers`asyncexecjpt`setformatresponse keys"];
  if[count m:`log`handlers`asyncexecjpt`setformatresponse except key deps;'"di.kxdash: missing dependencies: ",", " sv string m];
  if[not $[99h=type deps`log;all `info`warn`error in key deps`log;0b];'"di.kxdash: log must be a dict of `info`warn`error - see di.util.log"];
  if[not $[99h=type deps`handlers;all `register`list in key deps`handlers;0b];'"di.kxdash: handlers must have `register`list - see di.torq.handlers"];
  if[not all 100h<=type each deps`asyncexecjpt`setformatresponse;'"di.kxdash: asyncexecjpt and setformatresponse must be functions"];
  .z.m.loginfo:deps[`log]`info;
  .z.m.register:deps[`handlers]`register;
  .z.m.handlerlist:deps[`handlers]`list;
  .z.m.asyncexecjpt:deps`asyncexecjpt;
  if[registered;:.z.m.loginfo[`kxdash;"already wired - not registering again"]];
  wire deps`setformatresponse;
  .z.m.registered:1b;
  .z.m.loginfo[`kxdash;"KX Dashboards queries are on: .kxdash.dashexec published"];
  };
