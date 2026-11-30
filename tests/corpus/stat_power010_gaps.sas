/* STAT-POWER-010: an input total that the sample-size adjustment rounds to the
   minimum or below. SAS 9.4 (2026-11-29 runs) prints Nominal/Actual Total
   Sample Size, a row with Error = Invalid input, the adjustment NOTE and the
   WARNING "The actual sample size is less than the minimum required value in
   one of the scenarios in the output table." That row belongs to
   STAT-POWER-016; until then each step fails visibly with no listing.
   expect-rc: 2 */
options nosyntaxcheck;
proc power; twosamplemeans meandiff=1 stddev=1.2 ntotal=3 power=.; run;
proc power; onesamplemeans mean=1 stddev=1 ntotal=1.5 power=.; run;
