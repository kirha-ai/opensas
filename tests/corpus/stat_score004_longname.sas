/* expect-rc: 1
   STAT-SCORE-004 user error (message verified with SAS 9.4): a _NAME_ value
   longer than 32 bytes cannot name an OUT= score variable; SAS reports
   "The _NAME_ variable has a value of ... with a length of 36, which exceeds
   the maximum length of 32 allowed for a variable name." and stops the
   step. No listing. Data: invented. */
options nocenter validvarname=v7;
title;
data d; input x1 x2; datalines;
1 2
3 5
;
data cl; length _type_ $8 _name_ $40; _type_='SCORE'; _name_='abcdefghijklmnopqrstuvwxyz0123456789'; x1=1; x2=1; run;
proc score data=d score=cl out=o5; var x1 x2; run;
