/* expect-rc: 2
 * STAT-DATASET-003: a TYPE=CALISMDL member given as DATA= to PROC CALIS must
 * fail visibly (D-009 gap, STAT-CALIS-001 input data sets), never be analysed
 * as raw observations. Invented data.
 */
data mdl(type=calismdl); input x y @@; datalines;
1 2 2 3 3 5 4 4 5 7 6 6
;
proc calis data=mdl; path y <=== x; run;
