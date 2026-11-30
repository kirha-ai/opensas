/* expect-rc: 1
 * STAT-HPSPLIT-001: observations with a missing response or a nonpositive
 * or missing weight are not used (Chapter 68, WEIGHT Statement and Handling
 * Missing Values). With no valid observation SAS 9.4 stops with "HPSPLIT
 * stopped because the selected training set was empty." followed by the
 * invalid-weight count as an ERROR. Invented data.
 */
data d;
input y x1 w;
datalines;
1 1 0
. 2 1
3 3 -1
4 4 .
;
run;
proc hpsplit data=d;
model y = x1;
weight w;
run;
