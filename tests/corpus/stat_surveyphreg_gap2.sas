/* expect-rc: 2
   STAT-SURVEYPHREG-001 boundary, second set: the ATRISK Risk Set Sum of
   Weights header for a time variable whose second '_'-wrapped line would be
   wider than the column (SAS 9.4 keeps ab_cdefghijkl whole but splits
   abcdef_/ghijklmnopqrstu; no verified rule), with an odd length from 17
   and with a trailing '_' must fail visibly (D-009 gap) and print no table.
   Data: invented. */
options nosyntaxcheck nodate nonumber nocenter linesize=160;
title;
data s;
input st psu w t c x;
datalines;
1 1 2 5.1 1 1.2
1 1 3 3.4 0 0.5
1 2 3 2.2 1 0.3
1 2 3 9.0 1 1.9
2 1 4 8.1 1 1.6
2 1 4 2.9 1 0.2
2 2 2 3.7 1 2.2
2 2 2 6.8 1 0.9
;
data lt; set s; ab_cdefghijkl=t; abcdef_ghijklmnopqrstu=t; abcdefgh_ijklmnopqr=t; abcdefghijkl_=t; run;
proc surveyphreg data=lt atrisk; strata st; cluster psu; weight w; model ab_cdefghijkl*c(0)=x; run;
proc surveyphreg data=lt atrisk; strata st; cluster psu; weight w; model abcdef_ghijklmnopqrstu*c(0)=x; run;
proc surveyphreg data=lt atrisk; strata st; cluster psu; weight w; model abcdefgh_ijklmnopqr*c(0)=x; run;
proc surveyphreg data=lt atrisk; strata st; cluster psu; weight w; model abcdefghijkl_*c(0)=x; run;
