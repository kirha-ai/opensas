/* KEEP=, DROP=, RENAME= and WHERE= on PROC SORT OUT= and DUPOUT= apply when the
   input has 0 observations, and the sort order is still recorded. */
data e;
  length x y 8 c $3;
  x = 1; y = 2; c = 'a';
  stop;
run;
%macro show(d);
data _null_;
  length vars $200 name $32;
  id = open("&d");
  do i = 1 to attrn(id, 'nvars');
    name = varname(id, i);
    vars = catx(' ', vars, name);
  end;
  n = attrn(id, 'nlobs');
  put "&d: nobs=" n "vars=" vars;
  id = close(id);
run;
%mend;
proc sort data=e out=s1(keep=x); by x; run;
%show(s1)
proc sort data=e out=s2(drop=y rename=(x=z)); by x; run;
%show(s2)
proc sort data=e out=s3(where=(y > 0) keep=x y); by x; run;
%show(s3)
proc sort data=e(keep=x c) out=s4 nodupkey dupout=d4(keep=c); by x; run;
%show(s4)
%show(d4)
data ip;
  set e;
run;
proc sort data=ip; by y x; run;
%show(ip)
proc contents data=ip noprint out=cip(keep=name sorted sortedby); run;
data _null_;
  set cip;
  put "ip: " name= sorted= sortedby=;
run;
