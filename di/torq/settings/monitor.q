/ di.torq.proc.monitor defaults; see di/torq/proc/monitor/monitor.md
/ the pipe-delimited check csv; relative paths resolve under TORQXAPPHOME
configcsv:"appconfig/monitorconfig.csv"
/ the stored checkconfig, read in place of the csv and written on exit; empty for none; relative paths resolve under TORQXDATAHOME
configstored:""
/ how often to run due checks
runcheckinterval:0D00:00:05
/ how often to look for checks running too long
checkinginterval:0D00:00:07
/ how often to clear old checktracker rows
cleartrackinterval:0D01:00:00
/ checktracker rows older than this are cleared
agecheck:0D12:00:00
/ a check still running this long after its nextrun fails; a check with no connection is retried after this
lagtime:0D00:01:00
/ processes to connect to and collect log messages from
connections:`ALL
/ subscribe to every process's logmsg
logmsgsubscriber:1b
/ proctypes not subscribed to for logmsg: they publish none
logmsgexcludetypes:`tickerplant`chainedtp`segmentedtp`segmentedchainedtp
/ the monitor web page: html/ in this module, or a directory under TORQXAPPHOME
htmldir:""
/ subscribe to and check every process's heartbeats - see di.torq.heartbeat
heartbeatsubscribeenabled:1b
heartbeatsubscribetypes:`ALL
