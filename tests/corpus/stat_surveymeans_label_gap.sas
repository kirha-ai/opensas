/* expect-rc: 2
 * STAT-SURVEYMEANS-001: a LABEL statement inside the step. Valid SAS (the
 * label would add a Label column, as data set labels do in
 * stat_surveymeans_labels); step-level labels are not applied, so the step
 * must fail visibly instead of printing the unlabelled layout (D-009 gap).
 * Invented data.
 */
data lb;
input y;
datalines;
3
4
5
;
proc surveymeans data=lb;
var y;
label y='Spend amount';
run;
