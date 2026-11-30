/* STAT-REG-001 close-out: TYPE=CORR/COV input forms verified token for token
 * against batched SAS 9.4 runs (invented data). CORR/COV without a MEAN row
 * (means 0, also NOINT and BY), FREQ/WEIGHT named but not applied, ID ignored,
 * weighted PROC CORR OUTP= with SUMWGT (W replaces N in the intercept
 * crossproduct only), FREQ PROC CORR, a hand SUMWGT row, unequal N (smallest
 * over the MODEL/VAR variables of the step, one value for every MODEL),
 * DATA=x(TYPE=CORR|COV) overrides, interactive bare PRINT, OUTEST=/COVOUT,
 * MTEST, RESTRICT (also with WEIGHT and SUMWGT), PCOMIT=, OUTSSCP=, TEST.
 */
options nodate nonumber nocenter linesize=120 pagesize=max;
ods graphics off;
data a; input g x1 x2 y f w @@; datalines;
1 1 3 2.1 1 1.5 1 2 1 4.3 2 0.5 1 3 4 6.2 1 2.0 1 4 2 8.9 3 1.0 1 5 6 9.7 1 1.0 1 6 5 12.8 2 0.7
2 7 9 13.1 1 1.2 2 8 7 16.4 1 0.9 2 9 8 17.2 2 1.1 2 10 12 21.5 1 1.3 2 11 10 21.9 1 0.8 2 12 11 25.3 2 1.0
;
run;
proc corr data=a outp=c noprint; var x1 x2 y; run;
proc corr data=a outp=cb noprint; by g; var x1 x2 y; run;
data am; set a; if _n_ in (2,7) then x2=.; if _n_=5 then y=.; run;
proc corr data=am outp=cm noprint; var x1 x2 y; run;
/* P1: P1 corr no mean */
data c1(type=corr); set c; if _type_ ne 'MEAN'; run;
proc reg data=c1; model y = x1 x2; run; quit;
/* P1b: P1b corr no mean noint */
data c1(type=corr); set c; if _type_ ne 'MEAN'; run;
proc reg data=c1; model y = x1 / noint; run; quit;
/* P2: P2 cov no mean */
proc corr data=a outp=cv cov noprint; var x1 x2 y; run;
data cv1(type=cov); set cv; if _type_ not in ('CORR','MEAN'); run;
proc reg data=cv1; model y = x1 x2; run; quit;
/* P3a: P3a freq */
proc reg data=c; freq x2; model y = x1; run; quit;
/* P3b: P3b weight */
proc reg data=c; weight x2; model y = x1; run; quit;
/* P3c: P3c id */
proc reg data=c; id x2; model y = x1; run; quit;
/* P4a: P4a weighted corr */
proc corr data=a outp=cw noprint; weight w; var x1 x2 y; run;
proc print data=cw; run;
proc reg data=cw; model y = x1 x2; run; quit;
/* P4b: P4b freq corr */
proc corr data=a outp=cf noprint; freq f; var x1 x2 y; run;
proc print data=cf; run;
proc reg data=cf; model y = x1 x2; run; quit;
/* P4c: P4c sumwgt hand */
data cs(type=corr); set c; output; if _type_='N' then do; _type_='SUMWGT'; x1=20; x2=20; y=20; output; end; run;
proc reg data=cs; model y = x1 x2; run; quit;
/* P5: P5 unequal N */
data am; set a; if _n_ in (2,7) then x2=.; if _n_=5 then y=.; run;
proc corr data=am outp=cm noprint; var x1 x2 y; run;
proc print data=cm; run;
proc reg data=cm; model y = x1 x2; run; quit;
proc reg data=cm; model y = x1; run; quit;
/* P6a: P6a type override */
data u; set c; run;
proc reg data=u(type=corr); model y = x1 x2; run; quit;
/* P6b: P6b override cov on corr */
proc corr data=a outp=cv cov noprint; var x1 x2 y; run;
proc reg data=cv(type=cov); model y = x1; run; quit;
/* P6c: P6c override where */
data u; set c; run;
proc reg data=u(type=corr where=(_type_ ne 'STD' or 1)); model y = x1; run; quit;
/* P7: P7 bare print */
proc reg data=c; model y = x1; run; print; run; quit;
/* Q1: Q1 outest */
proc reg data=c outest=e; model y = x1 x2; run; quit;
proc print data=e; run;
/* Q1b: Q1b outest covout */
proc reg data=c outest=e2 covout; model y = x1; run; quit;
proc print data=e2; run;
/* Q2: Q2 mtest */
proc reg data=c; model y x2 = x1; mtest; run; quit;
/* Q3: Q3 restrict */
proc reg data=c; model y = x1 x2; restrict x1 = x2; run; quit;
/* Q6: Q6 pcomit */
proc reg data=c outest=ep pcomit=1; model y = x1 x2; run; quit;
proc print data=ep; run;
/* Q12: Q12 noint corr */
proc reg data=c; model y = x1 / noint; run; quit;
/* Q13: Q13 outsscp */
proc reg data=c outsscp=ss; model y = x1; run; quit;
proc print data=ss; run;
/* R1: R1 nomean by */
data cb1(type=corr); set cb; if _type_ ne 'MEAN'; run;
proc reg data=cb1; by g; model y = x1; run; quit;
/* R2: R2 sumwgt test restrict outest covout */
proc reg data=cw outest=ew covout; model y = x1 x2; test x1 = x2; run; quit;
proc reg data=cw; model y = x1 x2; restrict x1 = x2; run; quit;
/* R3: R3 weight restrict */
proc reg data=c; weight x2; model y = x1 x2; restrict x1 = x2; run; quit;
/* R4: R4 weight noint */
proc reg data=c; weight x2; model y = x1 / noint; run; quit;
/* R5: R5 freq mtest */
proc reg data=c; freq x1; model y x2 = x1; mtest; run; quit;
/* R6: R6 unequal two models */
proc reg data=cm; model y = x1; model y = x1 x2; run; quit;
/* R7: R7 unequal var */
proc reg data=cm; var x2; model y = x1; run; quit;
/* R9: R9 cov nomean noint */
proc corr data=a outp=cv cov noprint; var x1 x2 y; run;
data cv1(type=cov); set cv; if _type_ not in ('CORR','MEAN'); run;
proc reg data=cv1; model y = x1 / noint; run; quit;
/* R10: R10 nomean sumwgt */
data cw1(type=corr); set cw; if _type_ ne 'MEAN'; run;
proc reg data=cw1; model y = x1 x2; run; quit;
/* R11: R11 sumwgt by */
proc corr data=a outp=cwb noprint; by g; weight w; var x1 x2 y; run;
proc reg data=cwb; by g; model y = x1; run; quit;
