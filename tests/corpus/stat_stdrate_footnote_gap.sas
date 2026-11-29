/* expect-rc: 2
 * STAT-STDRATE-001: SAS 9.4 prints FOOTNOTE lines at the bottom of every
 * listing page (reference run 2026-11-29: after 32768 lines under
 * PAGESIZE=MAX); that placement is not implemented, so the step must fail
 * visibly (D-009 gap) instead of dropping the footnote. Invented data.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
ods graphics off;
data study; input age $ event total; datalines;
young 10 1000
old 30 1500
;
data reference; input age $ total; datalines;
young 20000
old 10000
;
footnote 'F1 footnote';
proc stdrate data=study refdata=reference method=direct stat=rate;
population event=event total=total; reference total=total; strata age; run;
footnote;
