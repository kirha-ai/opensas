/* GAP-appendmsgs: keep= naming a variable not on DATA= (DKRICOND=ERROR default):
   the "never been referenced" ERROR is followed by "Invalid DROP, KEEP, or
   RENAME option on file WORK.D." (real SAS run).
   expect-rc: 1 */
data d; x=1; y='a'; run;
proc append base=b data=d(keep=zz); run;
