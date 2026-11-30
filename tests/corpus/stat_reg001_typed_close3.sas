/* expect-rc: 1 (D-009: the SAS ERROR "Variable ZZ not found." is a user error)
 * STAT-REG-001 close-out (3), verified token for token against a batched SAS
 * 9.4 run (invented data): two FREQ / two WEIGHT statements on TYPE=CORR input
 * (the last one is named, neither applied); an unknown WEIGHT / ID / FREQ
 * variable (SAS: ERROR + "The previous statement has been deleted.", the step
 * continues); unequal N with x: and x1--x2 lists; PCOMIT= on a SUMWGT set.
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
data am; set a; if _n_ in (2,7) then x2=.; if _n_=5 then y=.; run;
proc corr data=am outp=cm noprint; var x1 x2 y; run;
/* T1: T1 two freq */
proc reg data=c; freq x1; freq x2; model y = x1; run; quit;
/* T2: T2 two weight */
proc reg data=c; weight x1; weight x2; model y = x1; run; quit;
/* T3: T3 weight unknown */
proc reg data=c; weight zz; model y = x1; run; quit;
/* T4: T4 colon list */
proc reg data=cm; model y = x:; run; quit;
/* T5: T5 dashdash list */
proc reg data=cm; model y = x1--x2; run; quit;
/* T7: T7 pcomit sumwgt */
proc reg data=cw outest=ep pcomit=1; model y = x1 x2; run; quit;
proc print data=ep; format _numeric_ 12.5; run;
/* T8: T8 id unknown and freq unknown */
proc reg data=c; id zz; freq qq; model y = x1; run; quit;
