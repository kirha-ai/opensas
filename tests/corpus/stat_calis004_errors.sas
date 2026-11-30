/* expect-rc: 1
 * STAT-CALIS-004: a second PVAR statement. SAS (reference run 2026-11-29):
 * "ERROR: You cannot use the PVAR statement more than once.", no listing.
 * Invented data.
 */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
data s;
 input y x z;
 datalines;
4 1 1
6 2 1
7 3 2
9 4 1
13 5 3
;
run;
proc calis data=s; path y <=== x z; pvar y = ev; pvar x = vx; run;
