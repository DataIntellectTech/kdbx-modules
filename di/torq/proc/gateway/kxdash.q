/ KX Dashboards through the gateway, TorQ's code/gateway/kxdash.q: a .z.ps pre hook catches a dashboard query,
/ .kxdash.dashexec dispatches it through asyncexecjpt, and a reply formatter turns the result into the message
/ KX Dashboards expects. Loaded with the gateway; nothing is wired until wirekxdash runs, when kxdash is set.

/ set once wirekxdash has run, so a second gateway init registers nothing
dashwired:0b;

/ ids of the dashboard query being run, `h`o`w`r`limit: dashpre sets it on every async message and dashexec takes it
dashparams:();

/ first item of a dashexec postback; reserved, as a reply whose postback starts with it is formatted for Dashboards
dashtag:`.kxdash.tag;

dashread:{[x]
  / a dashboard query as `h`o`w`r`limit`q (handle, ids, row limit and query string), or () for any other message;
  / only a query string that calls .kxdash.dashexec is caught, so anything else in the dashboard format runs plainly
  if[not (0h=type x) and 100h=type first x;:()];
  if[not (`f`w`r`x`u~first 1_ value first x) and (-3!x[4;1]) like "*.kxdash.dashexec*";:()];
  :`h`o`w`r`limit`q!(.z.w;last value x 1;x 2;x 3;x[4;0];x[4;1]);
  };

dashpre:{[x]
  / .z.ps pre hook: a dashboard query becomes its query string, with its ids kept for dashexec; other messages pass;
  / dashread is trapped, so a message it cannot read passes too
  p:@[dashread;x;()];
  .z.m.dashparams:$[count p;`q _ p;()];
  if[not count p;:x];
  .z.m.log[`info][`kxdash;"dashboard query w=",(-3!p`w),", r=",(-3!p`r),", limit=",(-3!p`limit),": ",-3!p`q];
  :p`q;
  };

dashexec:{[q;s;j]
  / .kxdash.dashexec: run q on servertypes s, joined with j, through the gateway; the reply goes to the dashboard
  p:.z.m.dashparams;
  .z.m.dashparams:();
  if[not $[99h=type p;.z.w~p`h;0b];'"kxdash: dashexec only runs from a dashboard query"];
  asyncexecjpt[q;s;j;(dashtag;`h _ p);0Wn];
  };

dashreply:{[status;r]
  / the Dashboards message for a tagged reply: rcv_msg with the result cut to the row limit, or snd_err
  p:r 1;
  d:r 3;
  if[not status;:(`.dash.snd_err;p`w;p`r;d)];
  :(`.dash.rcv_msg;p`w;p`o;p`r;$[0>type d;d;null p`limit;d;p[`limit] sublist d]);
  };

dashformat:{[status;sync;r]
  / di.asyncdispatch formatresponse: an async reply to a dashexec postback, (tag;ids;query;result), becomes a
  / Dashboards message, left unchanged if that fails; anything else is formatted as asyncdispatch's default
  if[(not sync) and (0h=type r) and (4=count r) and dashtag~first r;:@[dashreply status;r;r]];
  :$[not[status]and sync;'r;r];
  };

wirekxdash:{[hl]
  / install the reply formatter, publish the root entry points and register the .z.ps hooks; hl - handlers dep
  if[.z.m.dashwired;:.z.m.log[`info][`kxdash;"already wired - not registering again"]];
  (.z.m.ad`setformatresponse) dashformat;
  set[`.kxdash.dashexec;dashexec];
  / KX Dashboards expects .api.getFunctions on the process; an existing one is kept
  set[`.api.getFunctions;@[value;`.api.getFunctions;{{:()}}]];
  / a pre needs an exec owner; without one, own .z.ps with value, as KDB-X does
  if[not `exec in (hl[`list]`.z.ps)`phase;(hl`register)[`.z.ps;`exec;`kxdashdefault;0;value]];
  (hl`register)[`.z.ps;`pre;`kxdash;0;dashpre];
  .z.m.dashwired:1b;
  .z.m.log[`info][`kxdash;"KX Dashboards queries are on: .kxdash.dashexec published"];
  };
