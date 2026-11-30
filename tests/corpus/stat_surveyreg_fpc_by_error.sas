/* expect-rc: 1
 * STAT-SURVEYREG-001: with a BY statement a RATE= data set without the BY
 * variables is an ERROR (SAS 9.4: "Not all BY variables from data set D are
 * present in data set R1; ..."), no listing. Invented data.
 */
options nodate nonumber nocenter linesize=160 pagesize=500;
ods graphics off;
data d;
input g s y x;
datalines;
1 1 3 1
1 1 4 2
1 2 7 1
1 2 2 2
2 1 5 1
2 1 4 3
2 2 8 1
2 2 3 2
;
data r1;
input s _rate_;
datalines;
1 0.1
2 0.2
;
proc surveyreg data=d rate=r1; by g; strata s; model y=x; run;
