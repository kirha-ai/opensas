/* expect-rc: 1
   STAT-SCORE-003 user error (message verified with SAS 9.4 on the same
   steps). One MODEL statement with two dependent
   variables writes two PARMS rows with _MODEL_=MODEL1: "The score name
   MODEL1 occurs more than once in the _NAME_ variable in the SCORE= data
   set." No listing. Data: invented. */
options nocenter;
title;
data h; input x y y2; datalines;
1 2 3
2 4 4
3 5 7
;
proc reg data=h outest=e noprint; model y y2=x; run;
proc score data=h score=e out=o1 type=parms; var x; run;
