/* GAP-emptyoutputmore: PROC REPORT OUT= is built for a detail report and the
   one-row summary of an all-analysis report only. A GROUP report (and BREAK
   lines, COMPUTE blocks, a variable listed twice without an alias, an input
   without observations) puts rows or names into the data set that were not
   compared with SAS, so it stops loudly — no report, no data set — instead of
   writing a guessed data set. expect-rc: 2 */
data a; input g $ x; datalines;
b 2
a 1
a 3
;
proc report data=a nowd out=o; column g x; define g / group; run;
