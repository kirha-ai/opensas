/* expect-rc: 1
 * STAT-SPP-001: BY DESCENDING groups of PROC SPP (p.9398). The first group
 * (g=1) has no event, which SAS 9.4 reports as
 * "ERROR: No event records specified in the DATA= data set." and skips;
 * the next group (g=0) is still analysed. Invented data; the expected .txt
 * is the SAS 9.4 listing of this exact step (batched run, 2026-11-28).
 * Hand check: 2 events in the window, QUADRAT(2,2), both in quadrat (1,1):
 * expected 0.5, chi-square (1.5^2 + 3*0.5^2)/0.5 = 6.00 on 3 DF.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
ods graphics off;
data q; input x y ev zzz elev2;
datalines;
1 1 1 . .
2 3 1 . .
11 4 1 . .
7 2 0 5 1
12 2 0 6 2
3 3 0 7 .
;
title 'Q03 by notsorted descending';
data q3; set q; g=_n_>3; run;
proc sort data=q3; by descending g; run;
proc spp data=q3; by descending g; process p = (x, y / area=(0,0,10,10) event=ev) / quadrat(2,2); run;
