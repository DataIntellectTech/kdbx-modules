/ fixture helpers for test.csv, loaded from the repo root; init runs once per process, so run in its own q session

/ a private module function or variable, for white-box tests
mpriv:{[f] get ` sv `.m.di.0torq.0proc.0setter,f};

/ no-op logger in the shape of di.util.log's logdict
mocklog:{[] `info`warn`error!({[c;m]};{[c;m]};{[c;m]})};

/ settings from the shipped settings file, parsed the way di.torq.config does
shippeddefaults:{[]
  cc:use`di.torq.config;
  (cc`init)[enlist[`log]!enlist mocklog[]];
  (cc`parsefile)["di/torq/settings/setter.q"]
  };
