/* expect-rc: 1
 * STAT-DATASET-001: SAS 9.4 refuses PROC TRANSREG on a special (TYPE=) data set
 * (SAS 9.4 run on a TYPE=CORR member: the step stops with an ERROR); the
 * typed rows are never read as raw data. Invented data.
 */
data a(type=corr); input x y g @@; datalines;
1 2 1 2 3 1 3 5 1 4 4 2 5 7 2 6 6 2
;
proc transreg data=a; model identity(y) = identity(x); run;
