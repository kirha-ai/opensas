/* expect-rc: 2
 * STAT-SURVEYMEANS-001: a labelled analysis variable. SAS 9.4 adds a Label
 * column to the Statistics table (reference run 2026-11-29: `y  Spend
 * amount  5  4.000000 ...`); not implemented, so the step must fail visibly
 * instead of printing the unlabelled layout (D-009 gap). Invented data.
 */
data lb;
input y;
label y='Spend amount';
datalines;
3
4
5
;
proc surveymeans data=lb;
var y;
run;
