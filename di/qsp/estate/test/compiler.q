/ the test estate's compiler: qsp as a planner over policy/ and catalogue.csv, holding no data, its
/ plans run by the gateway on -gw
/   q compiler.q -p PORT -keys DIR -gw PORT
here:{[f] d:$[count i:where f="/";(1+last i)#f;"./"]; if["/"<>first d;d:system["cd"],"/",d]; :d;} string .z.f;
.Q.m.SP:(enlist here,"../../../../"),.Q.m.SP;
qsp:use`di.qsp;
o:.Q.opt .z.x;
p:qsp.fromfiles here,"policy";
qsp.planner[here,"catalogue.csv";first o`keys];
/ what d1 holds - an RDB's day - as the compiler would read it from the process
qsp.held[`d1;enlist .z.D];
/ the executor of class gw: the gateway, which takes only plans from the login agq
qsp.executors (enlist`gw)!enlist ([host:"localhost";port:"J"$first o`gw;login:`agq;pass:"x"]);
qsp.serve p;
