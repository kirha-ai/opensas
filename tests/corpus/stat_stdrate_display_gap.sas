/* expect-rc: 2
 * STAT-STDRATE-001: observed events of 7E8 and a study population-time of
 * 4.5E11 are printed by SAS 9.4 in E notation (reference run 2026-11-29:
 * "7E8", "4.5E11"); that display is not implemented, so the step must fail
 * visibly (D-009 gap) without printing a partial listing. Invented data.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
ods graphics off;
data d7; input age $ event total; datalines;
young 400000000 250000000000
old 300000000 200000000000
;
data dr3; input age $ total; datalines;
young 2000000
old 1000000
;
proc stdrate data=d7 refdata=dr3 method=direct stat=rate;
population event=event total=total; reference total=total; strata age; run;
