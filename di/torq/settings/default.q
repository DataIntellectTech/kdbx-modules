/ built-in framework defaults: the timer, servers, subscriptions, clienttracking, heartbeat, logmsg, logroll, querylog and roll settings

/ discovery - off unless the app turns it on
discoveryregister:0b                / register with the discovery service
connectionsfromdiscovery:0b         / get connection details from discovery, not process.csv
subscribetodiscovery:1b             / subscribe to discovery for new processes
discoveryretry:0D00:05              / how often to retry discovery; 0D means never
discovery:enlist`                   / discovery services to use if not in process.csv

/ timer
timerlogcall:1b                     / run timer jobs through the 0 handle, as TorQ; 0b keeps them out of the query log

/ connections
enabled:1b                          / track servers
hopentimeout:2000                   / hopen timeout in milliseconds
retry:0D00:05                       / how often to retry dead connections; 0D means never
tracknontorqprocess:1b              / track and register processes outside the framework
debug:0b                            / log each connection attempt
sockettype:(`symbol$())!`symbol$()  / proctype -> `tcp`tcps`unix to connect with; others use tcp
startupdeps:`symbol$()              / proctypes to wait for before init finishes; empty means none
startupdepsleep:1                   / seconds between checks for startupdeps
startupdepcycles:60                 / checks before init fails; 0W waits forever

/ server records
retain:`long$0D00:30                / how long to keep a closed server's record
autoclean:0b                        / drop expired records when a connection closes

/ subscriptions
autoreconnect:0b                    / resubscribe to processes previously subscribed to
checksubscriptionperiod:0D00:00:10  / how often to check subscriptions are connected; 0D means never
/ client tracking
clientsenabled:1b                  / track connections
clientsopencloseonly:0b            / track connections but not queries
clientsintrusive:0b                / ask each new kdb+ client for its details
clientsautoclean:1b                / not read
clientsretain:`long$0D02           / nanoseconds to keep a closed row
clientsmaxidle:`long$0D            / nanoseconds of idleness before a handle is closed; 0 means never

/ slow-subscriber cutoff
subcutenabled:0b                   / close handles whose send queue stays over subcutmaxsize
subcutmaxsize:100000000            / bytes queued to one handle that count as a breach
subcutbreachlimit:3                / breaches in a row before the handle is closed
subcutcheckfreq:0D00:01            / how often send queues are checked

/ heartbeats
heartbeatenabled:1b                     / publish and check heartbeats
heartbeatsubscribeenabled:0b            / subscribe to heartbeats
heartbeatdebug:1b                       / log warnings and errors
heartbeatpublishinterval:0D00:00:30     / how often heartbeats are published
heartbeatcheckinterval:0D00:00:10       / how often heartbeats are checked
heartbeatwarningtolerance:1.5           / warning after this many publish intervals without a heartbeat
heartbeaterrortolerance:2f              / error after this many publish intervals without a heartbeat
heartbeatsubscribetypes:`symbol$()      / proctypes to subscribe to heartbeats from; `ALL for all
heartbeatexcludetypes:`tickerplant`chainedtp`segmentedtp`segmentedchainedtp / proctypes never subscribed to: they publish no heartbeats

/ log messages
logmsglevels:`warn`error                / levels published as the logmsg table, for the monitor; any of info, warn, error

/ end of day roll - TorQ's .eodtime settings, read by the tickerplant, segmentedtp and gateway
rolltimezone:`GMT                       / timezone the tickerplants roll in
datatimezone:`GMT                       / timezone the tickerplants stamp data in
rolltimeoffset:0D00:00                  / roll time after midnight in rolltimezone

/ log rolling
logroll:enlist[`enabled]!enlist 0b      / redirect output to log files; off unless an app turns it on

/ query logging, as TorQ's .usage; the tickerplants and compression turn it off
querylog:`enabled`level`logtomemory`logtodisk`dir`localtime`ignorelist`flushtime`flushinterval!(1b;3;1b;1b;"logs";0b;`upd`.u.upd;86400;1800)
