/* GAP-meansleft: PROC MEANS CLASS details (SAS 9.4 M9).
   - Z12. on a CLASS variable lists at Z's default width 1 (10 shows as *);
     F12.2 lists like 12.2.
   - TIME8. of a value past 99 hours lists the hours alone.
   - A variable named in a second CLASS statement keeps its first definition
     (place and options); SAS warns and ignores the repeat.
   - GROUPINTERNAL with a one-label-per-value format groups as before;
     with ORDER=FORMATTED it is ignored with a WARNING.
   - PRELOADFMT alone changes nothing (WARNING); with EXCLUSIVE it drops from
     the whole analysis every value the user format does not cover (OTHER=
     covers all); EXCLUSIVE alone changes nothing.
   - A value a user format does not cover lists right-aligned.
   The WARNINGs make the run exit 1.
   expect-rc: 1 */
options nocenter;
data d;
  input g h t v c $;
  datalines;
1 1 1893373200 10 a
2 1 3600 20 b
2 2 3600 30 c
10 2 7200 40 d
3 1 -360000 50 a
;
proc format;
  value gf 1='One' 2='Two' 10='Ten' 3='Three';
  value lf 1,2='Low' 10='High' 3='Low';
  value pf 1='One' 2='Two' 5='Five';
  value of 1='One' 2='Two' other='Oth';
  value $cf 'a'='Alpha' 'b'='Beta';
run;
title 'Z12';
proc means data=d n sum; class g; format g z12.; var v; run;
title 'F12.2';
proc means data=d n sum; class g; format g f12.2; var v; run;
title 'TIME8';
proc means data=d n sum; class t; format t time8.; var v; run;
title 'TWO CLASS';
proc means data=d n sum; class g / descending; class h; class g; var v; output out=o1 sum=s; run;
title 'TWO CLASS b';
proc means data=d n sum; class g; class g / descending; var v; run;
title 'GI one-to-one';
proc means data=d n sum; class g / groupinternal; format g gf.; var v; run;
title 'GI formatted';
proc means data=d n sum; class g / groupinternal order=formatted; format g lf.; var v; run;
title 'PRELOAD alone';
proc means data=d n sum; class g / preloadfmt; format g gf.; var v; run;
title 'EXCL';
proc means data=d n sum; class g / preloadfmt exclusive; format g pf.; var v; output out=o3 sum=s; run;
title 'EXCL no preload';
proc means data=d n sum; class g / exclusive; format g pf.; var v; run;
title 'EXCL OTHER';
proc means data=d n sum; class g / preloadfmt exclusive; format g of.; var v; run;
title 'EXCL CHAR';
proc means data=d n sum; class c / exclusive preloadfmt; format c $cf.; var v; run;
title;
data _null_; file print; set o1; put g= h= _type_= _freq_= s=; run;
data _null_; file print; set o3; put g= _type_= _freq_= s=; run;
