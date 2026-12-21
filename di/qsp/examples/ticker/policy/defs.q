/ the q the ticker policy names: its clock, and who covers whom. It is part of the policy - reviewed
/ with the grants that call it - and qsp.fromfiles loads it before the CSVs, wherever the policy is
/ loaded: the compiler, and CI (q di/qsp/bin/policy.q -dir policy -init <hdb> policy/testclock.q -test).
/ The processes that hold the data never need it: a filter's call of clientsof runs as the filter
/ is applied, and the plan carries its result - clientId in `C1`C2

/ the policy clock: local time, as the tickerplant stamps time (.z.N, a local time of day). qsp's
/ default clock is .z.p, UTC: on a New York machine the delayed role's cutoff would be five hours
/ late and show it the live market. .ticker.now fixes the clock, for tests (testclock.q)
tickerclock:{[] n:@[get;`.ticker.now;0Np]; :$[null n;.z.P;n];};

/ which clients each trader covers. Entitlement data, so it lives here, with the policy, and a change
/ to it is reviewed like a grant. backfill.q copies it into the HDB, where compliance reads it as
/ the table coverage
coverage:([]user:`trader1`trader1`trader2;clientId:`C1`C2`C3);
clientsof:{[u] :exec clientId from coverage where user=u;};
ordersof:{[cids] :exec distinct orderId from select orderId from orders where clientId in cids;};
