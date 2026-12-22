/ a well-behaved module: everything it defines lives in its own namespace
/ used by examples/00_modulecheck.q

cache:(0#`)!();
get1:{[k] :cache k;};
put:{[k;v] .z.m.cache[k]:v;};

export:([get1;put]);
