/* STAT-DATASET-005: TYPE=EST data sets (S154 Appendix A, PDF pp. 10889-10890)
 * as produced by PROC REG OUTEST= [COVOUT]. Checks, against SAS 9.4M9 runs of
 * this program: data set type EST, reserved variables _MODEL_ _TYPE_ _NAME_
 * _DEPVAR_ _RMSE_ with SAS labels and lengths (_NAME_/_DEPVAR_ = longest
 * output variable name, at least 9, also under NOINT), input labels kept on
 * the parameter variables, PARMS/COV row layout (dependent = -1 in PARMS,
 * missing in COV), the COV block is symmetric, and the set round-trips into
 * PROC SCORE (TYPE=PARMS predicted values). Invented data; values printed at
 * 12 significant digits (the last two of 15 are floating-point residue).
 * Listed with PUT so the check does not depend on PROC PRINT column layout;
 * the expected file is that SAS listing without its blank step-separator lines.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
data sample;
 input x z y;
 label z='Zed label';
 datalines;
1 1 4
2 1 6
3 2 7
4 1 9
5 3 13
6 2 12
7 4 17
8 3 19
9 5 20
10 3 23
11 5 25
12 4 24
;
data s2; set sample; longregressorname=x; yy=y; a=z; run;
%macro d(ds);
proc contents data=&ds out=_c(keep=name type length varnum label) noprint; run;
proc sort data=_c; by varnum; run;
data _null_; file print; set _c; if _n_ = 1 then put "&ds";
  put name $char18. type 2. length 4. varnum 4. +2 label $char40.; run;
%mend;
proc reg data=sample outest=e1 covout noprint; model y=x z; run; quit;
%d(e1)
data _null_; file print; d = open('e1'); t = attrc(d, 'TYPE'); n = attrn(d, 'NOBS'); rc = close(d);
  put 'TYPE=' t 'NOBS=' n; run;
data _null_; file print; set e1;
  put (_model_ _type_ _name_ _depvar_) ($char10.) (_rmse_ intercept x z y) (best14. +1); run;
data _null_; file print;
  array c{3} intercept x z; array m{3,3} _temporary_; length nm $9;
  do i = 1 to 4; set e1 point=i;
    if _type_ = 'COV' then do; j + 1; do k = 1 to 3; m{j,k} = c{k}; end; end;
  end;
  sym = 1; do j = 1 to 3; do k = 1 to 3; if m{j,k} ne m{k,j} then sym = 0; end; end;
  put 'COV block symmetric: ' sym;
  stop;
run;
proc score data=sample score=e1 type=parms out=sc; var x z; run;
data _null_; file print; set sc; put x 3. z 3. y 4. +1 model1 best14.; run;
proc reg data=sample outest=e2 noprint; model y=x z; run; quit;
%d(e2)
proc reg data=s2 outest=e3 covout noprint; model yy=longregressorname a; run; quit;
%d(e3)
proc reg data=s2 outest=e4 covout noprint; model y=a / noint; run; quit;
%d(e4)
data _null_; file print; set e4;
  put (_model_ _type_ _name_ _depvar_) ($char10.) (_rmse_ a y) (best14. +1); run;
proc reg data=s2 outest=e6 covout noprint; model y=x; model longregressorname=a; run; quit;
%d(e6)
