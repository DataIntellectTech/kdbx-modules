/ di.torq.proc.setter defaults; see di/torq/proc/setter/setter.md
/ "static" builds the caches on a timer and "request" builds them when a request is written; any other value is static
mode:"static"
/ in static mode the time between builds is interval; it has no default, so set it in the app's settings
/ main cache builds, and cache requests in request mode, to keep on disk
cachestokeep:3
/ most MB that a component cache query may return
maxresultmb:1024
/ most rows that a component cache query may return from each server
maxrows:10000000
/ longest a component cache query may take before the gateway times it out
querytimeout:0D00:01:00
/ most days that a request query may cover, counting both ends of its date range
maxdatespan:7
/ hours that a main cache build or cache request is kept before the hourly flush deletes it
flushhours:24
/ processes to connect to
connections:`gateway`rdb
/ processes to wait for before the setter starts serving; read by di.torq
startupdeps:`gateway
/ seconds between checks for startupdeps
startupdepsleep:1
/ checks for startupdeps before the setter gives up; di.torq's own default is 60
startupdepcycles:3
