/* expect-rc: 1 (SAS WARNING "R-Square is computed incorrectly", D-009)
 * STAT-REGTYPED-001: PROC REG on TYPE=CORR input whose moments the
 * observation expansion cannot represent, fitted from the moments
 * (src/stat/reg_moment.zig). Verified token for token against a batched
 * SAS 9.4 run (STAT-REG-001 close-out evidence, cases S1, S5, S5b; invented
 * data): S1 pairwise PROC CORR OUTP= by group with unequal N gives an
 * indefinite matrix (SSE, R-Square, SE `.`); S5 N=10.5 gives fractional DF
 * (Error 7.5); S5b N=3 gives Error DF 0 (SSE printed, MSE and SE `.`).
 */
options nodate nonumber nocenter linesize=120 pagesize=max;
ods graphics off;
data a; input g x1 x2 y f w @@; datalines;
1 1 3 2.1 1 1.5 1 2 1 4.3 2 0.5 1 3 4 6.2 1 2.0 1 4 2 8.9 3 1.0 1 5 6 9.7 1 1.0 1 6 5 12.8 2 0.7
2 7 9 13.1 1 1.2 2 8 7 16.4 1 0.9 2 9 8 17.2 2 1.1 2 10 12 21.5 1 1.3 2 11 10 21.9 1 0.8 2 12 11 25.3 2 1.0
;
run;
proc corr data=a outp=c noprint; var x1 x2 y; run;
data am; set a; if _n_ in (2,7,9) then x2=.; if _n_ in (5,8) then y=.; run;
/* S1: indefinite pairwise matrix, BY groups */
proc corr data=am outp=cmb noprint; by g; var x1 x2 y; run;
proc reg data=cmb; by g; model y = x1 x2; run; quit;
/* S5: non-integer N */
data cn(type=corr); set c; if _type_='N' then do; x1=10.5; x2=10.5; y=10.5; end; run;
proc reg data=cn; model y = x1 x2; run; quit;
/* S5b: N below the number of variables plus one (error DF 0) */
data cn2(type=corr); set c; if _type_='N' then do; x1=3; x2=3; y=3; end; run;
proc reg data=cn2; model y = x1 x2; run; quit;
