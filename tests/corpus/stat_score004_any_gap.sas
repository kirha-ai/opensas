/* expect-rc: 2
   STAT-SCORE-004 loud gap: under VALIDVARNAME=ANY SAS 9.4 keeps a score
   name such as 'a b' unconverted (verified), but opensas runs ANY as V7
   and would convert it to a_b, so the step stops with a visible ERROR
   (D-009). Data: invented. */
options nocenter validvarname=any;
title;
data d; input x1 x2; datalines;
1 2
3 5
;
data c; length _type_ $8 _name_ $8; _type_='SCORE'; _name_='a b'; x1=1; x2=1; run;
proc score data=d score=c out=o; var x1 x2; run;
