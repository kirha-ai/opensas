/* STAT-SURVEYMEANS-001: variable labels (Label columns). Invented data.
 * Expected listing: SAS 9.4 output of this exact program (2026-11-29;
 * blank lines at step boundaries dropped). A label of any analysis variable
 * adds a 20-wide Label column to Statistics (every row of the variable) and
 * Stratum Information (first row); a categorical variable's label also to
 * Class Level Information. Labels wrap at word boundaries in 20; a single
 * longer word is cut at 20; a blank label counts as none. VARHEADER= has no
 * effect without DOMAIN or STRATA / LIST. ODS OUTPUT adds VarLabel ($ of
 * the longest label; truncated limits keep their 10.d formats).
 */
options nodate nonumber nocenter linesize=160;
data lb;
input y z g $ s;
label y='Spend amount' g='Group of student';
datalines;
3 1 a 1
4 2 b 1
5 2 a 2
6 7 b 2
;
title 'L1 numeric label';
proc surveymeans data=lb; var y; run;
title 'L2 labelled and unlabelled numeric';
proc surveymeans data=lb; var y z; run;
title 'L3 labelled categorical';
proc surveymeans data=lb; var y z g; run;
title 'L4 strata list';
proc surveymeans data=lb; strata s / list; var y g; run;
title 'L5 strata list numeric only';
proc surveymeans data=lb; strata s / list; var y z; run;
data lw; set lb; label y='A very long label for the spending amount variable in dollars' z='Averyveryverylongwordlabelthatexceeds' g=' '; run;
title 'L6 wrapped labels, blank categorical label';
proc surveymeans data=lw; var y z g; run;
data ls; set lb; label y='ab' g=' '; run;
title 'L7 short label, unlabelled class';
proc surveymeans data=ls; var y g; run;
data lc; set lb; label y=' ' g='Grp'; run;
title 'L8 only the categorical variable labelled';
proc surveymeans data=lc varheader=label; var y g; run;
title 'L9 ODS OUTPUT';
proc surveymeans data=lb varheader=namelabel; var y z g; ods output Statistics=st; run;
title;
data _null_; set st; file print; len=vlength(VarLabel);
if VarLabel ne ' ' then put VarName= VarLevel= VarLabel= N= len=; else put VarName= N= len=; run;
