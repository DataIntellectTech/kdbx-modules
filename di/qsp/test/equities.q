/ fixtures for the suites that run on the equities example (cache, locate): its database, built
/ once in $TMPDIR/qsp-test-db and reused, its policy, and helpers. Files a suite writes go in
/ .t.dir, made new here, for the suite to remove
/ expects qsp:use`di.qsp to have run

.t.tmp:$[count t:getenv`TMPDIR;t;"/tmp"];
.t.dir:.t.tmp,"/qsp-test-",string .z.i;
system"rm -rf ",.t.dir;
system"mkdir -p ",.t.dir;
.t.eqdir:.Q.m.mp[`di.qsp],"/examples/equities/";
system"l ",.t.eqdir,"mkhdb.q";
.t.db:.t.tmp,"/qsp-test-db";
if[()~key hsym`$.t.db;mkhdb[.t.db;5]];
system"l ",.t.db;
system"l ",.t.eqdir,"policy/defs.q";
.t.P:qsp.fromfiles .t.eqdir,"policy";

.t.eq:{[a;b]
  if[a~b;:1b];
  -1"  expected: ",.Q.s1 b;
  -1"  got:      ",.Q.s1 a;
  :0b;
  };
