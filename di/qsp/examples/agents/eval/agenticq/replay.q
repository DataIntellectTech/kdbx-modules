/ replay queries through qsp as their users, for score_like_surveillance.py: every row of each result
/   q replay.q -qsp QSPDIR -db DB -policy POLICY -in queries.json -out rows.json
/ queries.json: [{"persona":..,"q":..}, ...]; rows.json: the same list, each with "rows" (every row,
/ as .j.j writes it) or "error". This is what surveillance's replay does through its gateway.
o:.Q.opt .z.x;
here:(first o`qsp),"/examples/equities/";
system"l ",here,"setup.q";
qs:.j.k raze read0 hsym`$first o`in;
astable:{[r] :$[99h=type r;$[98h=type key r;0!r;enlist r];98h=type r;r;([]v:enlist r)];};
/ minutes, seconds and times as timespans: surveillance's replay reads rows through pandas, which
/ makes each a duration, and its scorer matches a duration against the truth's timespan
spans:{[t] c:cols[t] where (abs type each value flip t) in 17 18 19h; :$[count c;![t;();0b;c!{(`timespan$;x)} each c];t];};
one:{[x]
  r:@[{(1b;spans astable qsp.run[p;`$x`persona;x`q])};x;{(0b;x)}];
  :$[r 0;x,enlist[`rows]!enlist r 1;x,enlist[`error]!enlist r 1];
  };
(hsym`$first o`out) 0: enlist .j.j one each qs;
exit 0;
