/* STAT-SCORE-004: the PROC SCORE OUT= data set (SAS/STAT 15.4 ch.109,
   Output Data Set, pp.8911-8912): ID variables, else every DATA= variable;
   then BY variables; then one numeric score variable per _NAME_ value.
   Attributes settled by a batched SAS 9.4 run: DATA= variables keep type,
   length, format, informat and label; a BY variable found only on SCORE=
   follows the DATA= variables with the SCORE= attributes; score variables
   are numeric, length 8, no format and no label (a _LABEL_ variable is not
   used); invalid score names are converted (WARNING); a clashing name gets
   one step-wide suffix counter from 2 and the replaced name as its label;
   no data set label (checked in score_tests.zig); OUT= omitted gives DATAn and _LAST_.
   Data: invented. Expected: every listing token equals the SAS 9.4 listing
   of this program (formats show in the PROC PRINT listings; the PROC SQL headings are opensas's, SAS prints the dictionary column labels). */
options nodate nonumber nocenter ls=150 ps=max validvarname=v7;
%macro attrs(m);
proc sql;
select varnum, name, type, length, label from dictionary.columns where libname='WORK' and memname="%upcase(&m)" order by varnum;
select memname, nobs, nvar from dictionary.tables where libname='WORK' and memname="%upcase(&m)";
quit;
%mend;
data d;
  length name $6 grp $3;
  input name $ grp $ x1 x2 w;
  format x1 6.2 w comma8.; label x1='First X' name='Subject' grp='Group';
  informat x2 4.;
datalines;
aa A 1 2 10
bb A 4 6 20
cc B 2 . 30
dd B 3 1 40
;
data c;
  length _type_ $8 _name_ $40 _label_ $20;
  format x1 8.3; label x2='Coef X2';
  _type_='SCORE'; _name_='sLow'; _label_='Low score'; x1=1; x2=1; output;
  _type_='SCORE'; _name_='MiXed'; _label_=''; x1=2; x2=-1; output;
run;
proc datasets lib=work nolist; modify d(label='Input data'); modify c(label='Coefs'); quit;
title 'P1 all DATA= variables, two scores'; proc score data=d score=c out=o1; var x1 x2; run;
proc print data=o1; run; %attrs(o1)
title 'P2 ID variables only'; proc score data=d score=c out=o2; id x1 name; var x1 x2; run;
proc print data=o2; run; %attrs(o2)
data cb; length _type_ $8 _name_ $8 grp $3; format grp $5.; label grp='SGroup';
  grp='A'; _type_='SCORE'; _name_='s'; x1=1; x2=0; output;
  grp='B'; _type_='SCORE'; _name_='s'; x1=0; x2=1; output;
run;
title 'P3 BY on both data sets'; proc score data=d score=cb out=o3; by grp; var x1 x2; run;
proc print data=o3; run; %attrs(o3)
data cb2; set cb; rename grp=g2; run;
title 'P4 BY on SCORE= only'; proc score data=d score=cb2 out=o4; by g2; var x1 x2; run;
proc print data=o4; run; %attrs(o4)
title 'P5 BY on SCORE= only with ID'; proc score data=d score=cb2 out=o5; by g2; id name; var x1 x2; run;
proc print data=o5; run; %attrs(o5)
data ci; length _type_ $8 _name_ $40; _type_='SCORE'; x1=1; x2=0;
  _name_='12abc'; output; _name_='a-b c'; output; _name_='9'; output; _name_='x.y'; output;
  _name_='_ok'; output; _name_='abc$'; output; _name_=' lead'; output;
run;
title 'P6 invalid score names'; proc score data=d score=ci out=o6; var x1 x2; run; %attrs(o6)
data cx; length _type_ $8 _name_ $8; _type_='SCORE'; x1=1; x2=1; output; _name_='w'; x1=1; x2=2; output; run;
data cx; set cx; if _n_=1 then _name_='x1'; run;
title 'P7 score name clashes with an ID variable'; proc score data=d score=cx out=o7; id x1 name; var x1 x2; run;
proc print data=o7; run; %attrs(o7)
data cy; length _type_ $8 _name_ $8; _type_='SCORE'; x1=1; x2=0; _name_='x1'; output; _name_='x12'; output; _name_='a b'; output; _name_='a_b'; output; run;
title 'P8 rename counter'; proc score data=d score=cy out=o8; var x1 x2; run; %attrs(o8)
title 'P9 _LAST_ is the OUT= data set'; proc score data=d score=c out=o9; var x1 x2; run;
proc print; run;
title 'P10 OUT= omitted'; proc score data=d score=c; var x1 x2; run;
proc print; run; %attrs(data1)
title 'P11 OUT= replaces DATA='; data d2; set d; run; proc score data=d2 score=c out=d2; var x1 x2; run;
proc print data=d2; run; %attrs(d2)
data ce; set c; stop; run;
data de; set d; stop; run;
title 'P12 empty DATA='; proc score data=de score=c out=o12; var x1 x2; run; %attrs(o12)
title 'P13 empty SCORE='; proc score data=d score=ce out=o13; var x1 x2; run; %attrs(o13)
