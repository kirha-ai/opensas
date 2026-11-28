/* expect-rc: 2
 * STAT-QUANTSELECT-001: declarations, variable roles, WEIGHT and missing
 * value rules (SAS/STAT 15.4 pp.8467-8476, 8491). Invented data; the listing
 * was produced by SAS 9.4 on this exact program (probe 2026-11-28). 17 rows
 * read: weight 0, -1 and . exclude three, a missing response and a blank
 * CLASS level exclude two more, so 12 are used. The selection itself
 * (STAT-QUANTSELECT-002) is a loud D-009 gap after the pre-selection tables.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
data w; input g y x1 x2 c $ wt; datalines;
1 3 1 2 a 1
1 5 2 1 b 2
1 4 3 3 a 0
1 7 4 5 b -1
1 6 5 4 a .
1 8 6 7 b 1
1 9 7 6 a 1
1 . 8 9 b 1
1 10 9 8 . 1
1 11 10 12 a 1
1 12 11 10 b 1
. 4 1 2 a 1
. 6 2 3 b 1
. 5 3 1 a 1
. 7 4 6 b 1
. 9 5 4 a 1
. 8 6 7 b 1
;
proc quantselect data=w;
class c; weight wt;
model y = x1 x2 c;
run;
