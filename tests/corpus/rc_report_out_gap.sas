/* GAP-emptyoutputmore / GAP-emptyrest: PROC REPORT OUT= is built for detail,
   GROUP and one-row summary reports with SUMMARIZE breaks on the leftmost
   GROUP/ORDER variable. A BREAK on a nested variable (and COMPUTE blocks, a
   variable listed twice without an alias, an input without observations)
   puts rows or names into the data set that were not compared with SAS, so it
   stops loudly — no report, no data set — instead of writing a guessed data
   set. (A GROUP report, the former subject of this fixture, is built:
   report_out_group_break.sas.) expect-rc: 2 */
data a; input g $ h $ x; datalines;
b u 2
a u 1
a v 3
;
proc report data=a nowd out=o; column g h x; define g / group; define h / group; break after h / summarize; run;
