/* expect-rc: 2
 * STAT-CAUSALTRT-003: valid CLASS / PSMODEL / MODEL forms outside the
 * verified scope fail visibly (D-009 gap) and print nothing: here CLASS
 * DESCENDING together with ORDER=FREQ (SAS 9.4 breaks frequency ties in an
 * order not yet understood). Invented data.
 */
options nodate nonumber nocenter;
title; footnote;
data s;
input t y g $ x;
datalines;
1 1 a 1
0 0 b 2
1 0 c 3
0 1 a 4
1 1 b 2
0 0 c 5
1 2 a 3
0 3 b 1
;
run;
proc causaltrt data=s method=ipwr; class g(desc) / order=freq; psmodel t = g x; model y; run;
