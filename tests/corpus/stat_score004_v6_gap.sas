/* expect-rc: 2
   STAT-SCORE-004 loud gap: under VALIDVARNAME=V6 a score name longer than 8
   bytes is not verified against SAS, so the step stops with a visible
   ERROR (D-009) instead of creating a variable SAS may reject. Data: invented. */
options nocenter validvarname=v6;
title;
data d; input x1 x2; datalines;
1 2
3 5
;
data c; length _type_ $8 _name_ $12; _type_='SCORE'; _name_='longscore12'; x1=1; x2=1; run;
proc score data=d score=c out=o; var x1 x2; run;
