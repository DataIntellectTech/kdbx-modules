/ test helpers: mock deps, a capturing logger and a dashboard message builder; no sockets or files

/ a log that does nothing
nolog:`info`warn`error!3#enlist {[c;m]};

/ mock di.torq.handlers: register records (event;phase;name); list returns ownerlist, as di.torq.handlers a table
regs:([]event:`symbol$();phase:`symbol$();name:`symbol$());
ownerlist:([]phase:`symbol$();name:`symbol$();priority:`long$());
mockhandlers:`register`remove`list!({[e;p;n;pri;f] `regs insert (e;p;n);};{[e;p;n]};{[e] ownerlist});

/ mock gateway asyncexecjpt: records its five arguments
sent:();
mockexec:{[q;s;j;p;t] `sent set (q;s;j;p;t);};

/ mock asyncdispatch setformatresponse: keeps the formatter
fmt:(::);
mocksetfmt:{[f] `fmt set f;};

mockdeps:{[] `log`handlers`asyncexecjpt`setformatresponse!(nolog;mockhandlers;mockexec;mocksetfmt)};

/ the module's private namespace, for calling its internals directly
priv:{[] .m.di.0kxdash};

dashfn:{[f;w;r;x;u]
  / the dashboard's own function: replies to the caller with its query's result, or the error; self-contained, as it is sent
  neg[.z.w] @[{[f;w;r;x] (`.dash.rcv_msg;w;last value f;r;value x 1)}[f;w;r];x;{[w;r;e] (`.dash.snd_err;w;r;e)}[w;r]];
  };

/ a message in the KX Dashboards format: (fn;f;w;r;(limit;query);user), where last value f is the o id `o1
dashmsg:{[w;r;limit;qstr] (dashfn;{[a;b]}[`o1];w;r;(limit;qstr);`user)};

/ a dashexec query string, and a dashboard message for it
dashq:".kxdash.dashexec[\"select from trade\";`rdb`hdb;raze]";
qmsg:{[] dashmsg[5i;7i;100;dashq]};

/ the Dashboards connection test, which runs the dashboard's own function
connmsg:{[] dashmsg[5i;7i;100;"1+1"]};

/ async messages that are not dashboard queries, including near misses
others:{[] ((`.gw.addserverresult;1;2);"a+b";();({[a;b] a+b};1;2);(dashfn;1);(dashfn;1;2;3;4;5))};

/ dashexec as the query string calls it
rundash:{[] .kxdash.dashexec["select from trade";`rdb`hdb;raze]};

/ ids as dashexec sends them, without the handle
ids:`o`w`r`limit!(`o1;5i;7i;100);

/ a tagged reply with the given row limit and result
tagged:{[lim;res] (`.kxdash.tag;@[ids;`limit;:;lim];"q";res)};
trades:([]sym:`a`b`c;px:1 2 3f);
err:"error: boom";
