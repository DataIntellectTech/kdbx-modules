// async scatter-gather query coordinator
\l ::asyncdispatch.q

// module version from the VERSION file, checked by di.torq.depcheck
version:first read0`:::VERSION

export:([
  setformatresponse;setcallbacks;setavailableservers;setgetnextqueryid;setholdfn;
  addserver;removeserverhandle;
  addclientdetails;removeclienthandle;
  addserverresult;addservererror;
  execquery;execqueryto;runqueued;errorinflight;
  checktimeout;removequeries;removeinactive;removeclients;
  init;version])
