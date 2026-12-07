/ di.torq.proc.reporter defaults; see di/torq/proc/reporter/reporter.md
/ the pipe-delimited report csv; relative paths resolve under TORQXAPPHOME
inputcsv:"appconfig/reporter.csv"
/ log each querylogs message through the logger as well
writetostdout:1b
/ querylogs rows, and querystatus rows for finished runs, older than this are flushed every two minutes
flushqueryloginterval:1D00:00:00
/ processes to connect to
connections:`gateway`rdb`hdb
/ passed to di.email init; email is off until enabled - see di/email/email.md
email:(enlist`enabled)!enlist 0b
