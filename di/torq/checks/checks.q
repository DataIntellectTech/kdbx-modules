/ di.torq.checks - checks run on the process being checked; each returns ([]messages), empty when it passes

/ a whole number with thousands separators
numformat:{[x] reverse "," sv 3 cut reverse string `long$x};

timeformat:{[] (" " sv string `date`time$.z.p)," GMT"};

/ a dictionary as an html table
formatdict:{[d] "<table>",(raze {"<tr><td><b>",(string x),"</b></td><td> | ",(string y),"</td></tr>"}'[key d;value d]),"</table>"};

/ one message row, or none for an empty message
result:{[msg] ([]messages:$[count msg;enlist msg;()])};

/ tables in tablelist with fewer than required rows whose timecol is within period of currenttime
tablecount:{[tablelist;period;currenttime;timecol;required]
  counts:{[period;currenttime;timecol;t] count where period>currenttime-(0!value t)timecol}[period;currenttime;timecol] each tablelist,:();
  if[not any c:counts<required;:result ""];
  result "The following tables have not received the required number of updates (",(string required),
    ") in the last period of ",(string period),". The received count is shown below: <br/>",formatdict tablelist[where c]!counts where c
  };

/ tables in tablelist present here with no rows for date dt
hdbdatecheck:{[dt;tablelist]
  tl:tablelist where tablelist in tables[];
  counts:{[dt;t] count select from value t where date=dt}[dt] each tl;
  if[not any counts=0;:result ""];
  result "One or more of the historical databases have no records.<br />",
    "The following tables have recieved no updates for ",(string dt),".<br/><br/>",.Q.s tl where counts=0
  };

/ heap plus symbol memory over size bytes
memorycheck:{[size]
  if[size>=(.Q.w[]`heap)+.Q.w[]`symw;:result ""];
  result "This process exceeded the warning level of ",(numformat size)," bytes of allocated memory at ",timeformat[],"<br/>",
    "The output of .Q.w[] for this process has been listed below.<br/><br/>",formatdict .Q.w[]
  };

/ symbol memory over size bytes
symwcheck:{[size]
  if[size>=.Q.w[]`symw;:result ""];
  result "This process exceeded the warning for symbol size of ",(numformat size)," bytes at ",timeformat[],"<br />",
    "The output of .Q.w[] for this process has been listed below.<br/><br/>",formatdict .Q.w[]
  };

/ subscribers with more than messagesize bytes queued
slowsubscriber:{[messagesize]
  if[not count slowsubs:(key .z.W) where (sum each value .z.W)>messagesize;:result ""];
  subsdict:slowsubs!.z.W slowsubs;
  result "This alert is triggered when the subscription queue of a process grows too big.<br/>",
    "The dictionary below shows any subscribers with more than ",(string messagesize)," bytes in their queue:<br/>",
    (formatdict sum each subsdict),"The number of messages in each subscriber's queue is:",formatdict count each subsdict
  };
