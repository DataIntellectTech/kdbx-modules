/ the configuration a service sets up when it starts. -env picks the environment, and a couple
/ of settings differ between them, as they tend to. Loaded by 03_configdrift.q
/ like any real service it also has state that always differs between two processes - when it
/ started, the data it holds, the port it listens on - which a config comparison has to look past

.cfg.env:{[o] :$[`env in key o;`$first o`env;`prod];}.Q.opt .z.x;
.cfg.gateways:`gw1`gw2;
.cfg.timeout:$[.cfg.env=`prod;30000;5000];
.cfg.retries:3;
.cfg.symfile:`:/data/hdb/sym;
.cfg.tables:`trade`quote;
$[.cfg.env=`prod;.cfg.alerts:`ops;.cfg.debug:1b];

system"t ",string $[.cfg.env=`prod;1000;0];
system"P 10";

/ runtime state: different in every process, whatever the config
.app.started:.z.p;
trade:([]time:.z.p+til 3;sym:`a`b`c;price:10 20 30f);
system"p 0W";
