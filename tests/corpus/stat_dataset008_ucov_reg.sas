/* expect-rc: 1
 * STAT-DATASET-008: TYPE=UCOV data sets (S154 p. 10893). Invented data.
 * The UCOV member holds the rows SAS 9.4 PROC PRINCOMP NOINT COV OUTSTAT=
 * writes for 12 observations of x z y (UCOV = X'X/n, divisor n): MEAN, N,
 * UCOV rows, EIGENVAL and USCORE rows (ignored by REG). The listing equals a
 * SAS 9.4 run of this program token for token: REG on UCOV = the raw fit
 * (with MEAN), NOINT = the raw no-intercept fit, no MEAN = means 0, no N =
 * N 10000 with the SAS WARNING (rc 1).
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
data pu(type=ucov);
 length _TYPE_ $8 _NAME_ $8;
 input _TYPE_ $ _NAME_ $ x z y;
 datalines;
MEAN . 6.5 2.83333333333333 14.9166666666667
N . 12 12 12
UCOV x 54.1666666666667 22.5 121.166666666667
UCOV z 22.5 10 50.9166666666667
UCOV y 121.166666666667 50.9166666666667 272.916666666667
EIGENVAL . 336.269822678953 0.55888850315987 0.25462215122048
USCORE Prin1 0.40032210778617 0.1681841815338 0.90080868729128
USCORE Prin2 -0.4550012166882 0.88975948113255 0.03608266269216
USCORE Prin3 0.79543453711154 0.42431373630434 -0.4327143981353
;
run;
data _null_; file print; d=open('pu'); t=attrc(d,'TYPE'); n=attrn(d,'NOBS'); put 'PU TYPE=' t 'NOBS=' n; rc=close(d); run;
data copy; set pu; run;
data _null_; file print; d=open('copy'); t=attrc(d,'TYPE'); put 'COPY TYPE=' t '(SET does not copy TYPE=)'; rc=close(d); run;
data _null_; file print; d=open('copy(type=ucov)'); t=attrc(d,'TYPE'); put 'OVERRIDE TYPE=' t; rc=close(d); run;
title 'REG on TYPE=UCOV with MEAN: the raw fit with intercept';
proc reg data=pu; model y = x z; run; quit;
title 'REG NOINT on TYPE=UCOV: the raw no-intercept fit';
proc reg data=pu; model y = x z / noint; run; quit;
title 'TYPE=UCOV without MEAN: means are taken as 0';
data hu(type=ucov);
 length _type_ $8 _name_ $8;
 input _type_ $ _name_ $ x z y;
 datalines;
UCOV x 54.1666666666667 21.25 128.75
UCOV z 21.25 9.16666666666667 50.6666666666667
UCOV y 128.75 50.6666666666667 307.916666666667
N . 12 12 12
;
run;
proc reg data=hu; model y = x z; run; quit;
title 'TYPE=UCOV without N: N is set to 10000';
data hn(type=ucov); set hu; if _type_='N' then delete; run;
proc reg data=hn; model y = x z / noint; run; quit;
