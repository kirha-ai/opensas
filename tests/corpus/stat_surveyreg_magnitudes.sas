/* STAT-SURVEYREG-001: Data Summary and Fit Statistics number displays over
 * magnitudes (D-style column: Data Summary 5 decimals for 0.01 to 999, 7
 * below, 1 from 1000, none from 1e7; R-Square and Root MSE 4 significant
 * decimals for small values). Invented data. Expected text: the SAS 9.4
 * listing of this program.
 */
options nodate nonumber nocenter linesize=160 pagesize=500;
ods graphics off;
data mag;
input g y x w;
datalines;
1 0.001234 1 1
1 0.002 2 1
1 0.0015 4 1
2 0.012345 1 1
2 0.013 2 1
2 0.0125 4 1
3 0.0001 1 1
3 0.0004 2 1
3 -0.0002 4 1
4 0.5 1 1
4 0.6 2 1
4 0.45 4 1
5 5 1 1500
5 8 2 1600
5 7 4 1700
6 5 1 150000
6 8 2 160000
6 7 4 170000
7 5 1 12345678
7 8 2 22345678
7 7 4 32345678
8 -0.5 1 1
8 -0.6 2 1
8 -0.45 4 1
;
title 'Group 1';
proc surveyreg data=mag; where g=1; weight w; model y = x; run;
title 'Group 2';
proc surveyreg data=mag; where g=2; weight w; model y = x; run;
title 'Group 3';
proc surveyreg data=mag; where g=3; weight w; model y = x; run;
title 'Group 4';
proc surveyreg data=mag; where g=4; weight w; model y = x; run;
title 'Group 5';
proc surveyreg data=mag; where g=5; weight w; model y = x; run;
title 'Group 6';
proc surveyreg data=mag; where g=6; weight w; model y = x; run;
title 'Group 7';
proc surveyreg data=mag; where g=7; weight w; model y = x; run;
title 'Group 8';
proc surveyreg data=mag; where g=8; weight w; model y = x; run;
