/ the other side of 05_ipcaudit.q: two users connect to the service and change it, one of them
/ through a hot patch. The server has no -u, so the user name in each connection string is what
/ it sees in .z.u
/   started by 05_ipcaudit.q with -port

p:first(.Q.opt .z.x)`port;
alice:hopen`$"::",p,":alice:pw";
bob:hopen`$"::",p,":bob:pw";

alice".api.quote`a";                                             / read-only: nothing logged
alice".cfg.limits[`maxqty]:2500";                                / config change
bob".api.quote:{[s] :exec max price from trade where sym=s;}";   / hot-patched function
neg[bob]"system\"P 4\"";bob"";                                   / async (.z.ps) setting change
alice(set;`.cfg.mode;`maintenance);                              / functional query

neg[alice]".ex.done[]";neg[alice][];
exit 0;
