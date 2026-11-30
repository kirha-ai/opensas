/* expect-rc: 2
 * STAT-SURVEYMEANS-001: missing values in only some of the categorical
 * analysis variables. SAS 9.4 adds a Missing column to Class Level
 * Information when categorical variables have missing values (verified when
 * all of them do, stat_surveymeans_class_missing); the count shown for a
 * variable without missing values has no reference, so the step must fail
 * visibly (D-009 gap). Invented data.
 */
data a;
input g $ k;
datalines;
a 1
b 2
. 1
a 1
b 2
;
proc surveymeans data=a;
var g k;
class k;
run;
