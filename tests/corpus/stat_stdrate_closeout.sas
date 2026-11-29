/* expect-rc: 1
 * STAT-STDRATE-001 close-out: PROC STDRATE direct rate standardization rules
 * settled by SAS 9.4 (SAS/STAT 15.4) reference runs (2026-11-29). Expected
 * text is the SAS listing of this program; the log WARNINGs for reference
 * strata absent from the study (C16-C19, X06) make SAS exit 1. Invented
 * data.
 * C01 STRATA ORDER=FORMATTED, C03 REFDATA= data set options, C05 STRATA
 * statements contribute the union of their variables, C06 the first of two
 * REFERENCE statements is used, C07 BY variable also in REFDATA= (reference
 * split by BY group), C08 BY with an empty study prints nothing, C09 a
 * missing TOTAL= beside other observations (its events still count), C14 a
 * missing reference TOTAL= observation is skipped, C16 a study whose
 * observations are all excluded, C17-C19 stratum WARNINGs for formatted and
 * missing levels, C21 data set names wider than 22 characters, D01-D10 the
 * display of nonintegral counts and of rates and expected events in
 * several magnitude bands, MULT=1, 10, 1E6, 1E8, zero events; E01 a
 * negative lower limit prints 0, E02-E12 further display bands (expected
 * events, population-times, rates, MULT=100, 1E7, 1E9); X01, X10, X11 more
 * display bands (E notation below 1E-5), X04 REFDATA= BY groups absent from
 * the study are ignored, X06 a formatted missing level in the WARNING, X08
 * an empty REFDATA= without STRATA prints nothing (NOTE only).
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
ods graphics off;
data study;
input site age $ event total;
datalines;
1 young 10 1000
1 old 30 1500
;
data reference;
input site age $ total total2;
datalines;
9 young 20000 5000
9 old 10000 30000
;
run;
proc format; value $agef 'young'='Y' 'old'='A'; run;
title 'C01 order=formatted';
proc stdrate data=study refdata=reference method=direct stat=rate;
format age $agef.;
population event=event total=total; reference total=total; strata age / order=formatted; run;
title 'C03 refdata rename';
proc stdrate data=study refdata=reference(rename=(total2=tt)) method=direct stat=rate;
population event=event total=total; reference total=tt; strata age; run;
title 'C05 two strata statements rev';
proc stdrate data=study refdata=reference method=direct stat=rate;
population event=event total=total; reference total=total; strata; strata age; run;
title 'C06 two reference statements';
proc stdrate data=study refdata=reference method=direct stat=rate;
population event=event total=total; reference total=total; reference total=total2; strata age; run;
title 'C07 by var in refdata';
data st2; input site age $ event total; datalines;
1 young 10 1000
1 old 30 1500
2 young 12 1100
2 old 25 1400
;
data ref2; input site age $ total; datalines;
1 young 20000
1 old 10000
2 young 5000
2 old 30000
;
proc stdrate data=st2 refdata=ref2 method=direct stat=rate;
population event=event total=total; reference total=total; strata age; by site; run;
title 'C08 by empty study';
data s8; set st2; stop; run;
proc stdrate data=s8 refdata=reference method=direct stat=rate;
population event=event total=total; reference total=total; strata age; by site; run;
title 'C09 missing total beside other';
data s9; input age $ event total; datalines;
young 10 1000
young 5 .
old 30 1500
;
proc stdrate data=s9 refdata=reference method=direct stat=rate;
population event=event total=total; reference total=total; strata age; run;
title 'C14 ref total missing';
data r14; input age $ total; datalines;
young 20000
young .
old 10000
;
proc stdrate data=study refdata=r14 method=direct stat=rate;
population event=event total=total; reference total=total; strata age; run;
title 'C16 all excluded';
data s16; input age $ event total; datalines;
. 10 1000
. 30 1500
;
proc stdrate data=s16 refdata=reference method=direct stat=rate;
population event=event total=total; reference total=total; strata age; run;
title 'C17 formatted ref-only stratum msg';
data r17; input age $ total; datalines;
young 20000
old 10000
mid 300
;
proc format; value $agg 'young'='Young Group' 'old'='Old' 'mid'='Middle Group'; run;
proc stdrate data=study refdata=r17 method=direct stat=rate;
format age $agg.;
population event=event total=total; reference total=total; strata age; run;
title 'C18 missing level ref-only msg';
data r18; input age $ total; datalines;
young 20000
old 10000
. 300
;
proc stdrate data=study refdata=r18 method=direct stat=rate;
population event=event total=total; reference total=total; strata age / missing; run;
title 'C19 numeric missing level ref-only, numeric formatted';
data s19; input g event total; datalines;
1 10 1000
2 30 1500
;
data r19; input g total; datalines;
1 20000
2 10000
. 300
3 400
;
proc format; value gf 1='one' 2='two' 3='three'; run;
proc stdrate data=s19 refdata=r19 method=direct stat=rate;
population event=event total=total; reference total=total; strata g / missing; run;
proc stdrate data=s19 refdata=r19 method=direct stat=rate;
format g gf.;
population event=event total=total; reference total=total; strata g; run;
title 'C21 long names';
data studypopulationdata; set study; run;
data work.referencepopulations; set reference; run;
proc stdrate data=studypopulationdata refdata=referencepopulations method=direct stat=rate;
population event=event total=total; reference total=total; strata age; run;
title 'D01 nonintegral';
data d1; input age $ event total; datalines;
young 10.5 1000.25
old 30 1500.5
;
data dr1; input age $ total; datalines;
young 20000.5
old 10000
;
proc stdrate data=d1 refdata=dr1 method=direct stat=rate;
population event=event total=total; reference total=total; strata age; run;
title 'D02 expected small';
data dr2; input age $ total; datalines;
young 200
old 100
;
proc stdrate data=study refdata=dr2 method=direct stat=rate;
population event=event total=total; reference total=total; strata age; run;
title 'D03 expected large';
data dr3; input age $ total; datalines;
young 2000000
old 1000000
;
proc stdrate data=study refdata=dr3 method=direct stat=rate;
population event=event total=total; reference total=total; strata age; run;
title 'D04 mult=1';
proc stdrate data=study refdata=reference method=direct stat=rate(mult=1);
population event=event total=total; reference total=total; strata age; run;
title 'D05 mult=1e6';
proc stdrate data=study refdata=reference method=direct stat=rate(mult=1000000);
population event=event total=total; reference total=total; strata age; run;
title 'D06 mixed band';
data d6; input age $ event total; datalines;
young 4000 250000
old 3000 200000
;
proc stdrate data=d6 refdata=reference method=direct stat=rate;
population event=event total=total; reference total=total; strata age; run;
title 'D08 mult=10';
proc stdrate data=study refdata=reference method=direct stat=rate(mult=10);
population event=event total=total; reference total=total; strata age; run;
title 'D09 mult=1e8';
proc stdrate data=study refdata=reference method=direct stat=rate(mult=100000000);
population event=event total=total; reference total=total; strata age; run;
title 'D10 zero events';
data d10; input age $ event total; datalines;
young 0 1000
old 0 1500
;
proc stdrate data=d10 refdata=reference method=direct stat=rate;
population event=event total=total; reference total=total; strata age; run;
data study; input age $ event total; datalines;
young 10 1000
old 30 1500
;
data reference; input age $ total; datalines;
young 20000
old 10000
;
title 'E01 negative lower CL';
data e1; input age $ event total; datalines;
young 2 1000
old 1 1500
;
proc stdrate data=e1 refdata=reference method=direct stat=rate;
population event=event total=total; reference total=total; strata age; run;
title 'E02 expected 10-100 reftime 1000-10000';
data r2; input age $ total; datalines;
young 2000
old 1000
;
proc stdrate data=study refdata=r2 method=direct stat=rate;
population event=event total=total; reference total=total; strata age; run;
title 'E04 reftime under 100';
data r4; input age $ total; datalines;
young 20
old 10
;
proc stdrate data=study refdata=r4 method=direct stat=rate;
population event=event total=total; reference total=total; strata age; run;
title 'E05 tiny rates';
data e5; input age $ event total; datalines;
young 1 10000
old 3 15000
;
proc stdrate data=e5 refdata=reference method=direct stat=rate(mult=1);
population event=event total=total; reference total=total; strata age; run;
title 'E06 rates over 1e7';
proc stdrate data=study refdata=reference method=direct stat=rate(mult=1000000000);
population event=event total=total; reference total=total; strata age; run;
title 'E07 expected over 1e5';
data r7; input age $ total; datalines;
young 20000000
old 10000000
;
proc stdrate data=study refdata=r7 method=direct stat=rate;
population event=event total=total; reference total=total; strata age; run;
title 'E08 small time';
data e8; input age $ event total; datalines;
young 1 10
old 3 15
;
proc stdrate data=e8 refdata=reference method=direct stat=rate;
population event=event total=total; reference total=total; strata age; run;
title 'E09 mult=100';
proc stdrate data=study refdata=reference method=direct stat=rate(mult=100);
population event=event total=total; reference total=total; strata age; run;
title 'E10 ref 100-1000 nonint and 1000-10000 nonint';
data r10; input age $ total; datalines;
young 200.25
old 100
;
proc stdrate data=study refdata=r10 method=direct stat=rate;
population event=event total=total; reference total=total; strata age; run;
data r11; input age $ total; datalines;
young 2000.5
old 1000
;
proc stdrate data=study refdata=r11 method=direct stat=rate;
population event=event total=total; reference total=total; strata age; run;
title 'E12 mult=1e7';
proc stdrate data=study refdata=reference method=direct stat=rate(mult=10000000);
population event=event total=total; reference total=total; strata age; run;
title 'X01 time 100-1000';
data x1; input age $ event total; datalines;
young 1 100
old 3 150
;
proc stdrate data=x1 refdata=reference method=direct stat=rate;
population event=event total=total; reference total=total; strata age; run;
data bs; input site age $ event total; datalines;
1 young 10 1000
1 old 30 1500
2 young 12 1100
2 old 25 1400
;
data br1; input site age $ total; datalines;
1 young 20000
1 old 10000
;
title 'X04 extra ref by group';
data bs1; set bs; where site=1; run;
data br2; input site age $ total; datalines;
1 young 20000
1 old 10000
2 young 5000
2 old 30000
;
proc stdrate data=bs1 refdata=br2 method=direct stat=rate;
population event=event total=total; reference total=total; strata age; by site; run;
title 'X06 formatted missing level';
data x6s; input g event total; datalines;
1 10 1000
2 30 1500
;
data x6r; input g total; datalines;
1 20000
2 10000
. 300
;
proc format; value gf 1='one' 2='two'; run;
proc stdrate data=x6s refdata=x6r method=direct stat=rate;
format g gf.;
population event=event total=total; reference total=total; strata g / missing; run;
title 'X08 no strata empty ref';
data x8; set reference; stop; run;
proc stdrate data=study refdata=x8 method=direct stat=rate;
population event=event total=total; reference total=total; run;
title 'X10 rate under 1e-5';
data x10; input age $ event total; datalines;
young 1 1000000
old 3 1500000
;
proc stdrate data=x10 refdata=reference method=direct stat=rate(mult=1);
population event=event total=total; reference total=total; strata age; run;
title 'X11 expected under 0.1';
data x11r; input age $ total; datalines;
young 2
old 1
;
proc stdrate data=study refdata=x11r method=direct stat=rate;
population event=event total=total; reference total=total; strata age; run;
title;
