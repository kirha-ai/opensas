/* expect-rc: 2
   STAT-HPCANDISC-001 boundary: OUTSTAT= is a valid PROC HPCANDISC option
   whose TYPE=CORR data set belongs to STAT-HPCANDISC-004; the step must fail
   visibly (D-009 gap) and print nothing. Data invented (D-011). */
options nodate nonumber nocenter linesize=160 pagesize=max;
data t;
input g $ x1 x2;
datalines;
A 1 2
A 2 3
A 3 5
B 5 1
B 6 3
B 7 2
;
proc hpcandisc data=t outstat=s;
class g; var x1 x2;
run;
