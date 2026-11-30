/* STAT-SURVEYMEANS-001: Mean and Std Error magnitudes (the D12.3 cell
 * rule) and wide confidence limits. Invented data. Expected listing: SAS
 * 9.4 output of this exact program (2026-11-29; blank lines at step
 * boundaries dropped). Below 1e4 six decimals (more to keep three
 * significant digits), from 1e4 integers rounded half away from zero; the
 * limit columns keep one decimal count per column that fits 10 places.
 */
options nodate nonumber nocenter linesize=160;
data big; input y; datalines;
123456
234567
345678
150000
;
title 'M1 mean 1e5';
proc surveymeans data=big; var y; run;
data big2; set big; y=y*10; v=y*100; u=-y; run;
title 'M2 1e6 to 1e8, negative';
proc surveymeans data=big2; var y v u; run;
data big3; input y; datalines;
1
90000
-90000
5
;
title 'M3 small mean, large standard error';
proc surveymeans data=big3; var y; run;
data big4; input y; datalines;
99999
100000
;
title 'M4 rounding to 100000';
proc surveymeans data=big4; var y; run;
data mm; input y; datalines;
12345.678
12000.1
11000.2
13000.9
;
title 'M5 mean 12087';
proc surveymeans data=mm; var y; run;
data mm2; input y; datalines;
1000.123
9000.456
-5000.5
15000.25
;
title 'M6 thousands';
proc surveymeans data=mm2; var y; run;
data mm3; input y; datalines;
0.000123
0.000124
0.000125
;
title 'M7 tiny standard error';
proc surveymeans data=mm3; var y; run;
