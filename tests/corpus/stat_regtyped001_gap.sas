/* expect-rc: 2
 * STAT-REGTYPED-001: a TYPE=CORR set fitted from moments (here N=10.5) with
 * anything beyond a plain MODEL (here VIF) is not SAS-verified and stays a
 * loud gap. The other unverified forms (NOINT, FREQ/WEIGHT/ID, OUTEST=,
 * RIDGE=, PCOMIT=, TEST/MTEST, CODE, interactive statements, negative error
 * DF, an N with two decimals, an indefinite matrix with nonnegative SSE,
 * SUMWGT in TYPE=UCOV) are pinned by the captured-diagnostics test in
 * src/stat/reg_moment.zig and reg_typed.zig. Invented data.
 */
ods graphics off;
data a; input x y @@; datalines;
1 2 2 4 3 7 4 8 5 11
;
run;
proc corr data=a outp=c noprint; var x y; run;
data cn(type=corr); set c; if _type_='N' then do; x=4.5; y=4.5; end; run;
proc reg data=cn; model y = x / vif; run; quit;
