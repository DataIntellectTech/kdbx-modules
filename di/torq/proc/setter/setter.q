/ di.torq.proc.setter - AnyCache setter: builds caches through the gateway, writes them to disk and serves a read API; see setter.md

cfg:use`di.util.cfg;
named:cfg`named;
astimespan:cfg`astimespan;
aslong:cfg`aslong;
assym:cfg`assym;

opt:{[config;k;dflt] $[k in key config;config k;dflt]};

/ timers, connections and root names are set up once
registered:0b;

init:{[config;deps]
  / the full init is built in later commits
  '"di.torq.proc.setter: init is not implemented yet";
  };
