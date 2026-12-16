//Load core functionality into root module namespace
\l ::querylog.q

version:first read0`:::VERSION;

export:([init;getusage;readlog;flushusage;rolllog;setextension;clearextension;version])
