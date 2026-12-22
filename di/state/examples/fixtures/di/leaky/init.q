/ a module with the leaks bin/check.q is built to catch. Each line below works, and each one
/ changes the process for everyone else who loads it
/ used by examples/00_modulecheck.q

/ widens the console for the whole process
system"c 50 300";

/ a global namespace other code can collide with
.util.fmt:{[x] :.Q.s1 x;};

/ a root global (a bare assignment would stay inside the module, so this one is deliberate)
@[`.;`lastloaded;:;.z.p];

/ takes over connection-close handling from whatever set it before
.z.pc:{[h] -1"closed ",string h;};

/ "fixes" a built-in for everyone
.Q.fmt:{[x;y;z] :string z;};

f:{[x] :.util.fmt x;};
export:([f]);
