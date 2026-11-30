/* STAT-SPP-001: PROC SPP declarations and the default user-window listing:
 * observation counts, Summary of Point Pattern and the Pearson chi-square
 * quadrat test for CSR (S154 ch.114, physical pp.9391-9398, 9410). Covers
 * the default 10 x 10 quadrats without EVENT= (every row an event), EVENT=
 * with EDGECORR=OFF SEED= NODUP=TRUE(KEEP=AVG), QUADRAT(2,2) with two TREND
 * field covariates (Read/Used counts, a covariate outside the window), and
 * missing coordinates, duplicate events, a missing and a non 0/1 EVENT=
 * value and a point outside the window. Invented data. The expected .txt is
 * the SAS 9.4 listing of these exact steps (batched run, 2026-11-28).
 * Hand check, step 1: 12 distinct events in the window, 100 quadrats,
 * expected 0.12; 12 single-point quadrats give chi-square
 * (12*0.88^2 + 88*0.12^2)/0.12 = 104.67 on 99 DF.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
ods graphics off;
data p1; input x y ev cov;
datalines;
1 1 1 .
2 3 1 .
6 7 1 .
6 7 1 .
5 5 1 .
10 10 1 .
0 0 1 .
11 2 1 .
. 3 1 .
3 . 1 .
4 4 . .
4 6 2 .
7 2 0 5
8 8 0 .
1 9 0 3
1 9 0 4
. 2 0 6
3 3 1 7
;
title 'P02 no event no trend';
proc spp data=p1;
 process p = (x, y / area=(0,0,10,10));
run;
title 'P12 options';
proc spp data=p1 edgecorr=off seed=12 nodup=true(keep=avg);
 process p = (x, y / area=(0,0,10,10) event=ev);
run;
data q; input x y ev zzz elev2;
label elev2='My Label';
datalines;
1 1 1 . .
2 3 1 . .
11 4 1 . .
7 2 0 5 1
12 2 0 6 2
3 3 0 7 .
;
title 'Q01 names';
proc spp data=q; process p = (x, y / area=(0,0,10,10) event=ev) / quadrat(2,2);
 trend t1 = field(x,y,zzz); trend t2 = field(x,y,elev2); run;
title 'Q06 seed neg';
proc spp data=q seed=-5; process p = (x, y / area=(0,0,10,10) event=ev); run;
