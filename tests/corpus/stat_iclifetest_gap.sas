/* expect-rc: 2
 * STAT-ICLIFETEST-001: PROC ICLIFETEST declarations, roles (TIME, STRATA,
 * FREQ, BY) and observation selection are implemented, but every listing
 * starts with the EMICM survival estimates (STAT-ICLIFETEST-002) and their
 * imputation standard errors, drawn from a SAS random stream opensas has not
 * verified. The step must fail visibly (D-009 gap) without a partial listing.
 * Invented data.
 */
data cens;
input lo hi arm $ n;
datalines;
0 4 A 1
2 6 A 2
5 . A 1
3 3 B 1
1 7 B 1
. . B 1
;
run;
proc iclifetest data=cens impute(seed=1234);
time (lo, hi);
strata arm;
freq n;
run;
