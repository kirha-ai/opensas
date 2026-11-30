/* expect-rc: 2
 * STAT-CALIS-004: valid COV / MEAN / PCOV / PVAR / STD / VARIANCE forms
 * outside the verified slice fail visibly (D-009 gap) and print nothing:
 * a latent variable in PVAR (SAS treats a name outside the data as a
 * latent factor, STAT-CALIS-012), a PVAR variable outside the PATH model,
 * fixed and initial values (non-saturated model / iterations,
 * STAT-CALIS-002/-017/-020), a repeated name (equality constraint,
 * STAT-CALIS-019), an error covariance with y and a three-variable PCOV
 * list, the MEAN statement (mean structures) and the LINEQS statements
 * COV, STD and VARIANCE (STAT-CALIS-009). Invented data.
 */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
data s;
 input y x z w;
 datalines;
4 1 1 2
6 2 1 3
7 3 2 1
9 4 1 5
13 5 3 4
12 6 2 2
17 7 4 6
19 8 3 5
20 9 5 7
23 10 3 6
;
run;
proc calis data=s; path y <=== x; pvar f1; run;
proc calis data=s; path y <=== x; pvar w; run;
proc calis data=s; path y <=== x; pvar y = 0.5; run;
proc calis data=s; path y <=== x; pvar y = ev(0.5); run;
proc calis data=s; path y <=== x z; pvar x z = v v; run;
proc calis data=s; path y <=== x z; pcov y x; run;
proc calis data=s; path y <=== x z w; pcov x z w; run;
proc calis data=s; path y <=== x z; mean x z; run;
proc calis data=s; path y <=== x z; cov x z; run;
proc calis data=s; path y <=== x z; variance x; run;
proc calis data=s; path y <=== x z; std x; run;
