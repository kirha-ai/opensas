/* expect-rc: 2
   STAT-SURVEYPHREG-001 boundary, second set: the ATRISK Risk Set Sum of
   Weights header for a time variable longer than 9 characters outside the
   SAS-verified wrapping domain (riskHeader) must fail visibly (D-009 gap)
   and print no table: more than two '_' (abc_def_ghi_jkl, t_a_very_long; SAS 9.4 runs of
   held-out names with three or more '_' were mispredicted), '__'
   (abc__defghijkl), and a lowercase-to-uppercase change (survTimeLong; SAS
   also breaks before such an uppercase letter).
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
data lt; set s; abc_def_ghi_jkl=t; abc__defghijkl=t; survTimeLong=t; t_a_very_long=t; run;
proc surveyphreg data=lt atrisk; strata st; cluster psu; weight w; model abc_def_ghi_jkl*c(0)=x; run;
proc surveyphreg data=lt atrisk; strata st; cluster psu; weight w; model abc__defghijkl*c(0)=x; run;
proc surveyphreg data=lt atrisk; strata st; cluster psu; weight w; model survTimeLong*c(0)=x; run;
proc surveyphreg data=lt atrisk; strata st; cluster psu; weight w; model t_a_very_long*c(0)=x; run;
