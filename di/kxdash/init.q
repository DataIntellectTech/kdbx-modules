/ di.kxdash - KX Dashboards queries through the gateway, TorQ's code/gateway/kxdash.q as a module

\l ::kxdash.q

/ module version from the VERSION file, checked by di.torq.depcheck
version:first read0`:::VERSION

export:([init;version])
