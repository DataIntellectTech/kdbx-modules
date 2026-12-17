/ time-sharded query layer over the gateway: getdata/getdatafull (typed) and execquery (query string)

\l ::dataaccess.q

version:first read0`:::VERSION

export:([init;getdata;getdatafull;getdatato;execquery;setpartitions;setschemas;erroropen;
  shardresult;sharderror;removerequests;version])
