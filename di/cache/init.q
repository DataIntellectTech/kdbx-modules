/ Load core functionality into root module namespace
\l ::cache.q

version:first read0`:::VERSION;

export:([getperf;execute;setmaxindiv;setmaxsize;version])
