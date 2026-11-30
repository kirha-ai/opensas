/* expect-rc: 2
 * STAT-QUANTSELECT-001: BY groups, SELECTION=FORWARD Model Information.
 * Invented data; the listing was produced by SAS 9.4 on this exact program
 * (probe 2026-11-28): Model Information once before the first BY line, then
 * the first group (g=., missing BY values sort first) with 6 of 6 rows used.
 * The selection (STAT-QUANTSELECT-002) is a loud D-009 gap after the first
 * group's pre-selection tables.
 * Known whitespace-only difference: opensas centers the BY line even under
 * NOCENTER (shared BY-line helper); SAS prints it flush left.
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
proc sort data=w; by g; run;
proc quantselect data=w;
by g; class c;
model y = x1 x2 c / selection=forward;
run;
