/* expect-rc: 2
 * STAT-CALIS-001: the PRINT option (p.1512: adds KURTOSIS, RESIDUAL,
 * PLATCOV and EFFPART) must fail visibly and print nothing. A SAS 9.4 run
 * of this request (2026-11-29) prints kurtosis statistics, case-level
 * residual and leverage diagnostics, residual matrices, the elliptic
 * corrected chi-square and effects tables (STAT-CALIS-016/-022/-023/-026),
 * and PRINT also overrides NOPRINT. Invented data.
 */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
data s;
 input y x @@;
 datalines;
4 1 6 2 7 3 9 4 13 5 12 6 17 7 19 8 20 9 23 10 25 11 24 12
;
proc calis data=s print; path y <=== x; run;
proc calis data=s noprint print; path y <=== x; run;
