/* STAT-SCORE-004: VALIDVARNAME=ANY with valid score names scores as under
   V7, and a later VALIDVARNAME=V7 restores the V7 conversion of an invalid
   score name ('a b' -> a_b, with the SAS WARNING). Hand values: s1 = a_b =
   x1 + x2 = 3, 8. The listing equals the SAS 9.4 listing token for token.
   Data: invented. */
options nodate nonumber nocenter ls=120 ps=max validvarname=any;
data d; input x1 x2; datalines;
1 2
3 5
;
data c1; length _type_ $8 _name_ $8; _type_='SCORE'; _name_='s1'; x1=1; x2=1; run;
title 'ANY with a valid name'; proc score data=d score=c1 out=o1; var x1 x2; run;
proc print data=o1; run;
options validvarname=v7;
data c2; length _type_ $8 _name_ $8; _type_='SCORE'; _name_='a b'; x1=1; x2=1; run;
title 'V7 restored'; proc score data=d score=c2 out=o2; var x1 x2; run;
proc print data=o2; run;
