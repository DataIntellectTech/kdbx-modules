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
/ an infinity is not JSON: q writes 0w as a bare inf, which no reader parses, and ONE such value
/ voids the whole file rather than the one row - the usual source is min or max over a column that
/ is entirely null. Null them: a figure that is infinite is not one the scorer could match anyway.
/ Goes into nested values, because a list or a dict of lists arrives as one 0h column and an inf
/ inside it is just as unreadable. 0#x gives the null of x's OWN type - 0n in a real column is a
/ 'type error. Column-wise through flip, never ![t;();0b;c!...]: there `i is q's row index, so a
/ float column actually named i comes back as 0 1 2.
nullinf:{[x] t:type x; :$[0h=t;.z.s each x;t in -8 -9h;$[0w=abs x;first 0#enlist x;x];t in 8 9h;@[x;where 0w=abs x;:;first 0#x];x];};
finite:{[t] :flip nullinf each flip t;};
one:{[x]
  r:@[{(1b;finite spans astable qsp.run[p;`$x`persona;x`q])};x;{(0b;x)}];
  :$[r 0;x,enlist[`rows]!enlist r 1;x,enlist[`error]!enlist r 1];
  };
(hsym`$first o`out) 0: enlist .j.j one each qs;
exit 0;
