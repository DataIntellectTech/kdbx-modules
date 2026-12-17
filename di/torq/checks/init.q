/ di.torq.checks - TorQ's ready-made report checks, published by di.torq at root as .checks.*; see checks.md

\l ::checks.q

version:first read0`:::VERSION

export:([tablecount;hdbdatecheck;memorycheck;symwcheck;slowsubscriber;version])
