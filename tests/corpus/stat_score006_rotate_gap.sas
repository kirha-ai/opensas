/* expect-rc: 2
 * STAT-SCORE-006: PROC SCORE's official examples need only ROTATE=VARIMAX;
 * every other rotation (here QUARTIMAX, owned by the FACTOR tickets) is a
 * loud D-009 gap that prints nothing for the step (rotation tuning options
 * such as RCONVERGE=, NORM=, GAMMA= are gaps too: factor_tests.zig). Invented data.
 */
data scores;
input a b c d;
datalines;
1 2 3 1
2 1 5 4
3 4 4 2
4 3 8 6
5 6 7 3
6 5 9 9
;
proc factor data=scores rotate=quartimax score outstat=q;
run;
