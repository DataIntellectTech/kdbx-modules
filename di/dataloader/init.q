/ load core dataloader functions
\l ::dataloader.q               
/ load util submodule
util:use`.util
/ expose public function
version:first read0`:::VERSION;

export:([loadallfiles;addsortparams;sortparams;version])
