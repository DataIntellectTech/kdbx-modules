/ gw-exec.q - the ticker's gateway as it is, with exec.q loaded after it: what adding one line,
/ \l exec.q, to the end of the gateway would do, without changing the ticker repository
/   cd $TICKER/code && q <this directory>/gw-exec.q -p 5013 -plankeys KEYS/gw -agents qsp
/ run from the ticker's code directory, as its own gateway is. -gw names another gateway script
o:.Q.opt .z.x;
here:{[f] d:$[count i:where f="/";(1+last i)#f;"./"]; if["/"<>first d;d:system["cd"],"/",d]; :d;} string .z.f;
system"l ",$[`gw in key o;first o`gw;"gwOld.q"];
system"l ",here,"../../estate/exec.q";
-1"gateway with exec.q: plan keys ",(", " sv string key .exec.ring),"; plans only from ",", " sv string .exec.agents;
