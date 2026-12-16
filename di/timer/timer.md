## KDB+/Q Timer Function Library

A lightweight, customizable timer management library in kdb+/q for scheduling and executing time-based functions. This module supports fixed-interval scheduling, job metadata tracking, conditional disabling, and debug logging — ideal for systems requiring timed task orchestration.

---

### Features
- Register arbitrary functions with scheduling parameters
- Support for passing execution arguments to functions
- Five execution modes for timing alignment
- Tracks both scheduled and actual run timestamps
- Auto-disable based on time or run limits
- Control job activation, status, and failure handling
- Toggleable logging for development and troubleshooting

---


### Core Concepts
Timer jobs are tracked in **jobs**, an in-memory table storing job metadata:

| Column        | Type      | Description                                                           |
| ------------- | --------- | --------------------------------------------------------------------- |
| id            | symbol    | Unique function identifier                                            |
| func          | function  | Function to be executed, passed as a definition or symbol reference   |
| params        | list      | Parameters passed to the function if required                         |
| created       | timestamp | Time job was registered                                               |
| period        | timespan  | Scheduling interval; for modes 4 and 5, its whole minutes             |
| mode          | short     | Scheduling mode for computing run times, see "Execution Mode" section |
| prevstart     | timestamp | Scheduled time of previous run                                        |
| actualstart   | timestamp | Actual start time of previous run                                     |
| prevend       | timestamp | End time of previous run                                              |
| nextstart     | timestamp | time of next scheduled run                                            |
| runs          | int       | Count of successful executions                                        |
| status        | boolean   | Whether job is active (1b) or disabled (0b)                           |
| maxruns       | int       | Max number of runs before job is disabled                             |
| maxtime       | timestamp | Cutoff time for job scheduling                                        |
| disableonfail | boolean   | Flag to disable job on failure if enabled                             |
| startattime   | timestamp | Start specifically at provided time                                   |
| description   | string    | Free text description, as TorQ's timer                                |

---

### Execution Mode
Timer jobs use one of five scheduling modes, defined by the mode column:

| Mode     | Scheduling Logic                                             | Example                       |
| -------- | ------------------------------------------------------------ | ----------------------------- |
| 1        | Jobs scheduled one period after previous scheduled start time |                               |
| 2        | Jobs scheduled one period after previous actual start time    |                               |
| 3        | Jobs scheduled one period after previous end time             |                               |
| 4        | Jobs scheduled for the xth minute of every hour              | x = 0D00:10 : 13:10,14:10,15:10... |
| 5        | Jobs scheduled on the hour and in x minute intervals         | x = 0D00:15 : 13:00,13:15,13:30... |

---

### Adding Jobs
Functions shown below allow you to register new timer-based jobs with varying degrees of customization — ranging from full control over scheduling, parameters, and failure handling to simplified shortcuts for common use cases.

###### Function Parameters

| Parameter     | Type       | Description                                                           |
| ------------- | ---------- | --------------------------------------------------------------------- |
| id            | symbol     | Unique function identifier, must not already exist in jobs table     |
| func          | function   | Function to be executed when job runs                                 |
| params        | list       | Arguments to pass into the function at run time; stored as a list (`(),params`), so jobs with parameters of any type can share the table |
| period        | timespan   | Time period for next run time calculations, as TorQ's `.timer.repeat`; anything else is rejected. As in TorQ, a job whose next run falls outside its start and end times is disabled, so an infinite period runs once |
| mode          | short      | Scheduling mode to determine next run time; a mode outside 1-5 is rejected, and so is a mode 5 period under a minute |
| opts          | dictionary | Optional additional configuration parameters, specifics below         |

###### Function Options
| Option        | Type      | Description                                                   |
| ------------- | --------- | ------------------------------------------------------------- |
| maxruns       | int       | Number of times for function to execute before being disabled |
| maxtime       | timestamp | End time: as in TorQ, a job whose next run would fall after it is disabled |
| disableonfail | boolean   | By default: 1b, will automatically disable jobs if they fail  |
| startattime   | timestamp | First run time. As TorQ's timer, for modes 1-3 an unset start runs now and a past start aligns forward on its period |
| dupcheck      | boolean   | By default: 1b, as TorQ's `repeat`/`once`: a job with the same function and parameters as an existing one is rejected |
| description   | string    | Free text description. Default "" |

#### addjob.custom
Lets you fully define a scheduled job by specifying its function, parameters, timing, mode, and options.
```q
timer.addjob.custom[`job1;{show x};("Hello!");0D00:10;4;(enlist `maxruns)!(enlist 3)];
timer.addjob.custom[`job2;{show x+y};(2;3);0D00:15;5;(`maxtime`startattime)!(2025.07.30D17:00:000;2025.07.30D09:00:000)];
timer.addjob.custom[`job3;{show "Hello, world!"};();0D00:00:05;1;(enlist`description)!enlist "greeting"];
```

#### addjob.default
Streamlined way to create a simple job with set default options i.e. not maxruns,maxtime or startattime and will automically disable on fail
```q
timer.addjob.default[`job4;{show "Mode 2"};();0D00:00:15;2];
```

#### addjob.simple 
Provides a fast way to schedule a job using sensible defaults — ideal for quick setup when you only need to specify a function, its interval, and minimal configuration. Schedule mode is defaulted to 1.
```q
timer.addjob.simple[`job5;{show "Hi"};0D00:00:30]
```

#### addjob.once
A one-off job that runs once at `runtime`, as TorQ's `.timer.once`.
```q
timer.addjob.once[`job6;{show x};enlist "once";2025.07.30D09:00:00]
```

---

### Control & Monitoring
The timer system includes a suite of control functions that let you start, stop, and inspect timer jobs with precision. These utility functions ensure operational flexibility while maintaining the integrity of the scheduling loop.

#### init
```q
logging:use`di.util.log
timer.init[enlist[`log]!enlist `info`warn`error!(logging.info;logging.warn;logging.error)]
```
- Purpose: Initializes the timer scheduler by hooking .z.ts to main[].
- Deps: the dict must hold the injected `log` dependency (`` `info`warn`error `` functions); init errors without it. Optional `debug`, `logcall` and `cycletime` keys set the customisations below.
- Effect: Establishes a recurring loop that checks for jobs due to run based on cycletime. If .z.ts is already defined, it safely preserves and wraps it.
- Failed jobs: every failed run is logged through `log`error`, whatever `debug` is set to, naming the job id and the error, as TorQ's timer does. A job with `disableonfail` set (the default) is disabled, and the message says it will not be rescheduled.
- Usage: Call once when starting your timer system or restarting after timer.disable[].

#### disable
```q
timer.disable[]
```
- Purpose: Stops the timer execution loop by restoring the original .z.ts handler.
- Effect: Prevents main[] from being automatically triggered, effectively pausing scheduled job execution.
- Safety: Checks if .z.ts was previously saved before attempting to revert it.
- Usage: Useful during maintenance, debugging, or when manually controlling job flow

#### enablejobs
```q
timer.enablejobs[`job1]
timer.enablejobs[`job1`job2]
```
- Purpose: Reactivates one or more jobs by setting status:1b in jobs table.
- Usage: Accepts a single symbol or list of job IDs. Jobs will resume scheduling and execution as normal.

#### disablejobs
```q
timer.disablejobs[`job3]
timer.disablejobs[`job4`job5]
```
- Purpose: Deactivates one or more jobs by setting status:0b, preventing them from being picked up by the scheduler.
- Usage: Ideal for temporarily suspending jobs without deleting their metadata.

#### deletejobs
```q
timer.deletejobs[`job3]
timer.deletejobs[`job4`job5]
```
- Purpose: Removes jobs from jobs table. Can be done without disabling loop.
- Usage: Ideal for re-defining job params wihtout interrupting other jobs.

#### removefunc
```q
timer.removefunc[myfunc;enlist 1]
```
- Purpose: Removes every job running `func` with `params`, as TorQ's `.timer.removefunc`.

#### getactivejobs
```q
timer.getactive[]
```
- Purpose: Queries jobs table and returns all currently active jobs (status=1b).
- Output: Returns a table of job rows, allowing inspection of current scheduling, metadata, and run statistics.
- Usage: Useful for dashboarding, monitoring job health, or debugging live workflows

#### getalljobs
```q
timer.getalljobs[]
```
- Purpose: Viewing the full jobs table.
- Output: Returns all records in the jobs table.
- Usage: Useful for viewing all jobs stored in the jobs table.

---

### User Customisations
These are global control variables and can be adjusted by the user, if no changes are provided the default values are used.
#### Debug
The debug variable can be modified by providing the init function a dictionary including `debug as the key and a boolean as the corresponding value.
```q
timer.init[`log`debug!(logdep;1b)]
```
- Purpose: Enables verbose logging for job execution.
- Type: Boolean (1b for enabled, 0b for disabled).
- Usage: When set to 1b, job execution attempts and errors are also written to the console with timestamps and context via .msg.info and .msg.err. Failed jobs go to the injected `log` whatever this is set to.
- Default: 0b (disabled).
This is useful during development or troubleshooting to inspect scheduler behavior.
#### Log Call
The logcall variable can be modified by providing the init function a dictionary including `logcall as the key and a boolean as the corresponding value.
```q
timer.init[`log`logcall!(logdep;1b)]
```
- Purpose: Logs function execution in usage logs through 0 handle.
- Type: Boolean (1b for enabled, 0b for disabled).
- Usage: Enables 0 handle logging for tracking function exection. 
Default: 1b (enabled).
This is useful for production use to ensure application is operating as expected 
#### Cycle Time
The cycletime variable can be modified by providing the init function a dictionary including `cycletime as the key and a integer value (in ms) as the corresponding value.
```q
timer.init[`log`cycletime!(logdep;1000)]
```
- Purpose: Sets the interval (in milliseconds) between scheduler checks for jobs that are due to run.
- Type: Integer.
- Usage: Controls how frequently .z.ts triggers the main execution loop main[].
- Default: 1000 (1 second).
Adjust this value to increase responsiveness or reduce CPU usage, depending on the expected job timing precision.
#### Current Timestamp
The current timestamp can be modified by providing a timestamp inside a lambda as the argument for the setcp function.
```q
timer.setcp[{.z.p}]
```
- Purpose: Internal function defined for returning timestamps for all internal logic.
- Type: Function, returns timestamp.
- Usage: Allows the user to overwrite all internal timestamps used for scheduling.
- Default: {.z.p}.
This is useful for backtesting and simulation.

### Example 
```q
// Import timer module as timer
timer:use`di.timer

// View dictionary of functions
timer

// Configure jobs to run

helloFunc:{show "Hello from job 1"};
timer.addjob.simple[`job1;helloFunc;0D00:00:05];

echoFunc:{show x};
timer.addjob.custom[`job2;echoFunc;enlist "Echo this!";0D00:00:10;2;(enlist `maxruns)!(enlist 3)];

.func.timeAligned:{show "On the quarter hour"};
timer.addjob.default[`job3;`.func.timeAligned;();0D00:15;5];

// Initialize with the injected logger and set the cycletime
logging:use`di.util.log;
timer.init[`log`cycletime!(`info`warn`error!(logging.info;logging.warn;logging.error);500)];

// Enable and disable jobs manually if needed
timer.disablejobs[`job3]
timer.enablejobs[`job3]

// View all active jobs
timer.getactivejobs[]

// Temporarily halt job execution
timer.disable[]

// Restart scheduler loop again later
timer.enable[]
``````

## Version

`timer.version` is the module version, read from the `VERSION` file.
