/* expect-rc: 2
   STAT-SURVEYPHREG-001 boundary, second set: combinations whose SAS listing
   is not verified must fail visibly (D-009 gap) and print no table: a MODEL
   without covariates inside BY groups or with ATRISK, a BY group whose every
   observation is excluded, NOMCAR with every MODEL value missing, and an
   ATRISK table for a time variable name wider than the verified column.
   Data: invented. */
options nosyntaxcheck nodate nonumber nocenter linesize=160;
title;
data s;
input st psu w t c x f;
datalines;
1 1 2 5.1 1 1.2 1
1 1 . 3.4 0 0.5 2
1 2 3 2.2 1 0.3 1
1 2 3 9.0 1 1.9 1
2 1 4 8.1 1 1.6 1
2 1 4 2.9 1 0.2 2
2 2 2 3.7 1 2.2 1
2 2 2 6.8 1 0.9 1
;
data mx; set s; x=.; run;
data bx; set s; if st=2 then x=.; run;
data lt; set s; survival_time=t; run;
proc surveyphreg data=s; by st; cluster psu; weight w; model t*c(0)=; run;
proc surveyphreg data=s atrisk; strata st; cluster psu; weight w; model t*c(0)=; run;
proc surveyphreg data=bx; by st; cluster psu; weight w; model t*c(0)=x; run;
proc surveyphreg data=mx nomcar; strata st; cluster psu; weight w; model t*c(0)=x; run;
proc surveyphreg data=lt atrisk; strata st; cluster psu; weight w; model survival_time*c(0)=x; run;
