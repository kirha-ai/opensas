/* Descriptors of the PROC UNIVARIATE output data sets (Base SAS Procedures
   Guide: Statistical Procedures, UNIVARIATE, "OUT= Output Data Set in the
   OUTPUT Statement" pp. 460-468): data set label and type, variable labels.
   - the data set type is OUT, OUTTABLE, OUTHIST or OUTKERN;
   - the label names the percentile definition only when a percentile is
     requested (QRANGE, MODE and RANGE alone do not);
   - a PCTLPTS= label writes the point with D8. (2.5000, 100.0, 0);
   - NORMAL= is accepted as the alias of NORMALTEST=.
   Every line of the expected output is real SAS 9.4 M9 output. */
options nodate nonumber linesize=200 pagesize=max;
data d; input x y g $ w f; label x='X value'; format y 6.2; datalines;
1 2.5 a 1 2
2 3.5 a 2 1
3 1.5 b 1 3
4 6.5 b 3 1
5 4.5 b 1 2
6 7.5 a 2 2
;
%macro show(ds, tag);
proc contents data=&ds out=_c(keep=varnum name type length label format formatl formatd memlabel typemem) noprint; run;
proc sort data=_c; by varnum; run;
data _null_; file print; set _c; if _n_=1 then put "M|&tag|" memlabel +(-1) '|' typemem +(-1) '|'; put "C|&tag|" varnum '|' name +(-1) '|' type '|' length '|' label +(-1) '|'; run;
%mend;
proc univariate data=d noprint; var x; output out=v1 qrange=qr; run; %show(v1,qrange_only)
proc univariate data=d noprint; var x; output out=v2 median=md; run; %show(v2,median_only)
proc univariate data=d noprint; var x; output out=v3 q1=q p99=p; run; %show(v3,q1_p99)
proc univariate data=d noprint; var x; output out=v4 pctlpts=2.5 50 99.5 100 0 pctlpre=p; run; %show(v4,pctlpts)
proc univariate data=d noprint; var x; output out=v5 mode=mo range=r; run; %show(v5,mode_range)
proc univariate data=d noprint; var x; histogram x / kernel outkernel=v6 noplot; run; %show(v6,outkernel)
proc univariate data=d noprint pctldef=3; var x; output out=v7 median=md normal=nt probn=pn; run; %show(v7,normal_alias)
proc univariate data=d noprint; var x; weight w; output out=v8 median=md; run; %show(v8,weighted)
proc univariate data=d noprint; var x y; output out=v9 pctlpts=10 pctlpre=a b pctlname=ten; run; %show(v9,pctlname)
proc univariate data=d noprint outtable=v10; var x; run;
proc contents data=v10 out=_c(keep=memlabel typemem) noprint; run;
data _null_; file print; set _c(obs=1); put "M|outtable|" memlabel +(-1) '|' typemem +(-1) '|'; run;
proc univariate data=d noprint; var x; histogram x / outhistogram=v11 noplot; run;
proc contents data=v11 out=_c(keep=memlabel typemem) noprint; run;
data _null_; file print; set _c(obs=1); put "M|outhist|" memlabel +(-1) '|' typemem +(-1) '|'; run;
