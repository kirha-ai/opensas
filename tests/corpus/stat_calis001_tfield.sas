/* STAT-CALIS-001 close-out: the t value field of the PATH and variance
 * tables beyond (-10, 100): 4 decimals below 100 in magnitude, 1 decimal
 * from 100 up (921.1, 357.8, -374.1, -169.0, -29.7328). Invented data
 * y = +-2x + s*e; expected = SAS 9.4 / SAS/STAT 15.4 listing of the same
 * program (reference run 2026-11-29) with gradient residue (about 1E-15,
 * true value exactly 0) printed as the exact 0 (user decision 2026-11-29).
 */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
data d5;
 input y x;
 datalines;
2.5 1
3.5 2
6.25 3
7.75 4
10.0 5
12.75 6
13.25 7
16.125 8
17.875 9
20.375 10
21.625 11
24.0 12
;
title 'T5';
proc calis data=d5; path y <=== x; run;
data d6;
 input y x;
 datalines;
2.8 1
3.2 2
6.4 3
7.6 4
10.0 5
13.2 6
12.8 7
16.2 8
17.8 9
20.6 10
21.4 11
24.0 12
;
title 'T6';
proc calis data=d6; path y <=== x; run;
data d19;
 input y x;
 datalines;
-1.5 1
-4.5 2
-5.75 3
-8.25 4
-10.0 5
-11.25 6
-14.75 7
-15.875 8
-18.125 9
-19.625 10
-22.375 11
-24.0 12
;
title 'T19';
proc calis data=d19; path y <=== x; run;
data d20;
 input y x;
 datalines;
-1.2 1
-4.8 2
-5.6 3
-8.4 4
-10.0 5
-10.8 6
-15.2 7
-15.8 8
-18.2 9
-19.4 10
-22.6 11
-24.0 12
;
title 'T20';
proc calis data=d20; path y <=== x; run;
data d23;
 input y x;
 datalines;
1 1
-7 2
-4.5 3
-9.5 4
-10 5
-7.5 6
-18.5 7
-15.25 8
-18.75 9
-17.75 10
-24.25 11
-24 12
;
title 'T23';
proc calis data=d23; path y <=== x; run;
