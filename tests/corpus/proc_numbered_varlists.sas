/* BUG-meansvarrange: numbered range lists (v1-v3, v3-v1) and the special
   name lists in the Base procedures' list statements. Every procedure used
   to keep only the two endpoints of a range (v2 silently dropped), MEANS
   ignored CLASS _CHARACTER_, and a second MEANS ID statement replaced the
   first. Expected output verified against SAS 9.4. */
data b;
  input k1 k2 k3 y c $ d $;
  datalines;
1 1 1 5 p u
1 1 2 6 p v
1 2 1 7 q u
2 1 1 8 q v
2 1 1 9 q v
;

title 'MEANS VAR range, OUTPUT stat(range)= and name ranges';
proc means data=b noprint;
  var k1-k3 y;
  output out=o1 mean(k1-k3)=a1-a3 sum=s1-s4;
run;
proc print data=o1; run;

title 'MEANS descending VAR range';
proc means data=b noprint;
  var k3-k1;
  output out=o2 sum=;
run;
proc print data=o2; run;

title 'MEANS CLASS range and CLASS _CHARACTER_';
proc means data=b noprint nway;
  class k1-k3;
  var y;
  output out=o3 n=n mean=m;
run;
proc print data=o3; run;
proc means data=b noprint nway;
  class _character_;
  var _numeric_;
  output out=o4 sum=;
run;
proc print data=o4; run;

title 'MEANS repeated ID statements accumulate';
proc means data=b noprint;
  class k1;
  id k2;
  id k3;
  var y;
  output out=o5 mean=;
run;
proc print data=o5; run;

title 'SORT BY ranges';
proc sort data=b out=s1; by descending k3-k1; run;
proc print data=s1; run;
proc sort data=b out=s2; by k3-k1; run;
proc print data=s2; run;

title 'MEANS BY range';
proc sort data=b out=s3; by k1-k2; run;
proc means data=s3 noprint;
  by k1-k2;
  var y;
  output out=o6 sum=;
run;
proc print data=o6; run;

title 'PRINT ID/VAR ranges, TRANSPOSE VAR descending range';
proc print data=b; id k1-k3; var k3-k1; run;
proc transpose data=b out=t; var k3-k1; run;
proc print data=t; run;

title 'DATA step KEEP descending range';
data z; set b; keep k3-k1; run;
proc print data=z; run;
