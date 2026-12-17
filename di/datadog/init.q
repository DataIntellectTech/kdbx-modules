\l ::datadog.q

version:first read0`:::VERSION;

/ export functions to be accessible outside private
export:([
  init:init;
  getmetriclog:{.z.m.metriclog}; / metric table
  geteventlog:{.z.m.eventlog}; / event table
  sendmetric:{[dict].z.m.sendmetric[dict]};
  sendevent:{[dict].z.m.sendevent[dict]};
  version:version
  ])
