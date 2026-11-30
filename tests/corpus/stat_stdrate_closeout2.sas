/* expect-rc: 1
 * STAT-STDRATE-001 close-out 3: PROC STDRATE rules settled by SAS 9.4
 * (SAS/STAT 15.4) reference runs (2026-11-29). Expected text is the SAS
 * listing of this program (form-feed blank before each title removed per
 * corpus convention); the log WARNINGs and the final ERROR make SAS exit 1.
 * Invented data. Steps that stop with an ERROR are asserted in
 * `STAT-STDRATE-001 close-out 3 ...` (src/stat/stdrate_tests.zig); only the
 * last step here (M03) ends with one.
 * F01-F04 FOOTNOTE lines at the bottom of each PAGESIZE=20 page (" " fill
 * lines), with two footnotes, without a title and with BY groups;
 * S01/S02 MISSING in either of two STRATA statements applies to all STRATA
 * variables, S03 without MISSING; M01-M04 formatted missing character
 * STRATA levels (M03: "ERROR: The reference total is missing in the stratum
 * age=Miss."); B02 the same one-to-one BY format in both data sets; E01 an
 * empty REFDATA= with STRATA variables ("NOTE: No observations ...", no
 * listing).
 */
options nodate nonumber nocenter linesize=120 pagesize=20;
ods graphics off;
data study; input age $ site $ event total; datalines;
young A 10 1000
young B 5 800
old A 30 1500
old B 12 900
young . 4 300
old . 6 400
;
data reference; input age $ site $ total; datalines;
young A 20000
young B 15000
old A 10000
old B 8000
young . 3000
old . 2000
;
title 'F01 ps20 two footnotes';
footnote 'F1 footnote'; footnote2 'F2 second';
proc stdrate data=study refdata=reference method=direct stat=rate;
population event=event total=total; reference total=total; strata age; run;
title; footnote 'F02 only footnote no title';
proc stdrate data=study refdata=reference method=direct stat=rate;
population event=event total=total; reference total=total; strata age; run;
data sb; set study; g=1; output; g=2; output; run;
proc sort data=sb; by g; run;
title 'F04 by'; footnote 'F4 by';
proc stdrate data=sb refdata=reference method=direct stat=rate;
by g;
population event=event total=total; reference total=total; strata age; run;
footnote;
options pagesize=max;
title 'S01 strata age; strata site / missing';
proc stdrate data=study refdata=reference method=direct stat=rate;
population event=event total=total; reference total=total; strata age; strata site / missing; run;
title 'S02 strata age / missing; strata site';
proc stdrate data=study refdata=reference method=direct stat=rate;
population event=event total=total; reference total=total; strata age / missing; strata site; run;
title 'S03 strata age site';
proc stdrate data=study refdata=reference method=direct stat=rate;
population event=event total=total; reference total=total; strata age site; run;
data st2; input age $ event total; datalines;
young 10 1000
old 30 1500
;
proc format; value $af 'young'='Y' 'old'='O' ' '='Miss'; value $bf 'young'='Y' 'old'='O'; value gf 1='one' 2='two'; run;
data st4; input age $ event total; datalines;
young 10 1000
old 30 1500
. 5 500
;
data rf4; input age $ total; datalines;
young 20000
old 10000
. 4000
;
title 'M01 formatted missing level in both';
proc stdrate data=st4 refdata=rf4 method=direct stat=rate;
format age $af.;
population event=event total=total; reference total=total; strata age / missing; run;
title 'M02 blank formatted missing level, reference only';
proc stdrate data=st2 refdata=rf4 method=direct stat=rate;
format age $bf.;
population event=event total=total; reference total=total; strata age / missing; run;
title 'M04 formatted missing level, reference only';
proc stdrate data=st2 refdata=rf4 method=direct stat=rate;
format age $af.;
population event=event total=total; reference total=total; strata age / missing; run;
data rb; set reference; g=1; output; g=2; total=total*2; output; run;
proc sort data=rb; by g; run;
title 'B02 same BY format in both data sets';
proc stdrate data=sb refdata=rb method=direct stat=rate;
by g; format g gf.;
population event=event total=total; reference total=total; strata age; run;
data empty; set reference; stop; run;
title 'E01 empty REFDATA= with STRATA';
proc stdrate data=st2 refdata=empty method=direct stat=rate;
population event=event total=total; reference total=total; strata age; run;
title 'M03 formatted missing level, study only';
proc stdrate data=st4 refdata=st2 method=direct stat=rate;
format age $af.;
population event=event total=total; reference total=total; strata age / missing; run;
title;
