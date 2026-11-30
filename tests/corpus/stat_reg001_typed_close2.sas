/* STAT-REG-001 close-out (2): more TYPE=CORR/SSCP input forms, verified token
 * for token against a batched SAS 9.4 run (invented data): unequal N with a
 * numbered variable list (smallest over x1-x2 and y), FREQ and WEIGHT together
 * ("Weight:" line first, neither applied), OUTSSCP= and RIDGE= on a weighted
 * PROC CORR OUTP= set (Intercept row = SUMWGT, N row = N), and a hand
 * TYPE=SSCP set with SUMWGT (means = sums / SUMWGT, DF from N).
 */
options nodate nonumber nocenter linesize=120 pagesize=max;
ods graphics off;
data a; input g x1 x2 y f w @@; datalines;
1 1 3 2.1 1 1.5 1 2 1 4.3 2 0.5 1 3 4 6.2 1 2.0 1 4 2 8.9 3 1.0 1 5 6 9.7 1 1.0 1 6 5 12.8 2 0.7
2 7 9 13.1 1 1.2 2 8 7 16.4 1 0.9 2 9 8 17.2 2 1.1 2 10 12 21.5 1 1.3 2 11 10 21.9 1 0.8 2 12 11 25.3 2 1.0
;
run;
proc corr data=a outp=c noprint; var x1 x2 y; run;
proc corr data=a outp=cw noprint; weight w; var x1 x2 y; run;
data am; set a; if _n_ in (2,7,9) then x2=.; if _n_ in (5,8) then y=.; run;
/* S2: S2 unequal list */
proc corr data=am outp=cm noprint; var x1 x2 y; run;
proc reg data=cm; model y = x1-x2; run; quit;
proc reg data=cm; model y = x1; run; quit;
/* S4: S4 freq and weight */
proc reg data=c; freq x1; weight x2; model y = x1; run; quit;
/* S6: S6 sumwgt outsscp ridge */
proc reg data=cw outsscp=sw outest=ew ridge=0.1; model y = x1 x2; run; quit;
proc print data=sw; format _numeric_ 12.5; run;
proc print data=ew; format _numeric_ 12.5; run;
/* S8: S8 sscp sumwgt */
data ss(type=sscp); input _TYPE_ $ _NAME_ $ Intercept x y; datalines;
SSCP Intercept 5 15 21
SSCP x 15 55 75
SSCP y 21 75 103
N . 5 5 5
SUMWGT . 9 9 9
;
proc reg data=ss; model y=x; run; quit;
