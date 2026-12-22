/* GAP-emptyoutputmore: PROC CONTENTS prints a "Sort Information" table after
   the variable list of a member that has a sort record (SAS 9.4M9 run, Linux
   UTF-8 session: Sortedby, Validated YES, Character Set ASCII, then
   `Sort Option NODUPKEY|NODUPREC`; SORTSEQ=LINGUISTIC adds Collating Sequence
   before the Sort Option row and Locale / Strength / ICU Version Number after
   it). The title is centred over the table. An unsorted member and a DATA
   step copy print none; SHORT prints the key list alone under "SortedBy";
   OUT= with NOPRINT prints nothing. `work._all_` lists the WORK members. */
data a;
  input g $ x y;
  datalines;
b 2 5
a 1 4
a 3 6
;
title 'unsorted: no block';
proc contents data=a; run;
proc sort data=a out=s1; by g; run;
title 'one key';
proc contents data=s1; run;
proc sort data=a out=s2; by descending g x; run;
title 'descending key';
proc contents data=s2; run;
title 'varnum';
proc contents data=s2 varnum; run;
title 'short';
proc contents data=s2 short; run;
title 'short, key shorter than the title';
proc contents data=s1 short; run;
proc sort data=a out=s3 nodupkey; by g; run;
title 'nodupkey';
proc contents data=s3; run;
proc sort data=a out=s4 noduprec; by g x y; run;
title 'noduprec';
proc contents data=s4; run;
proc sql; create table q as select * from a order by x desc, g; quit;
title 'sql order by';
proc contents data=q; run;
proc sort data=a out=s5 nodupkey sortseq=linguistic; by g; run;
title 'linguistic nodupkey';
proc contents data=s5; run;
data c; set s1; run;
title 'data step copy: no block';
proc contents data=c; run;
title 'out= noprint: nothing';
proc contents data=s1 out=o noprint; run;
proc datasets lib=work nolist; delete a s2 s3 s4 s5 q o; quit;
title 'work._all_';
proc contents data=work._all_; run;
