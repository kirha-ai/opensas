/* expect-rc: 2
 * STAT-CALIS-006: valid MODEL and PATH parameter forms outside the
 * verified slice fail visibly (D-009 gap) and print nothing: a PATH outside
 * the MODEL scope (SAS WARNING, then model 1 is a saturated MSTRUCT model,
 * STAT-CALIS-011), a MODEL without a main model statement (MSTRUCT), the
 * shared MODEL/PROC options (here NOSTAND, STAT-CALIS-016/-029), a
 * group-level statement after MODEL (STAT-CALIS-003), initial values
 * (STAT-CALIS-020), fixed values (non-saturated, STAT-CALIS-012), a
 * repeated name (equality constraint, STAT-CALIS-019), a name starting
 * with '_' (p.1729: may clash with the generated _Parm/_Add names).
 * Invented data.
 */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
data sample;
 input x z y group $ weight freq;
 datalines;
1 1 4 A 1 1
2 1 6 A 2 1
3 2 7 A 1 2
4 1 9 A 1 1
5 3 13 A 2 1
6 2 12 A 1 1
7 4 17 B 1 1
8 3 19 B 2 2
9 5 20 B 1 1
10 3 23 B 1 1
11 5 25 B 2 1
12 4 24 B 1 1
;
run;
proc calis data=sample; path y <=== x z; model 1; run;
proc calis data=sample; model 1; run;
proc calis data=sample; model 1 / nostand; path y <=== x z; run;
proc calis data=sample; model 1; path y <=== x z; var y x z; run;
proc calis data=sample; path y <=== x z = b1(0.5) b2; run;
proc calis data=sample; path y <=== x z = 0.5 b2; run;
proc calis data=sample; path y <=== x z = b b; run;
proc calis data=sample; path y <=== x z = _myparm b2; run;
