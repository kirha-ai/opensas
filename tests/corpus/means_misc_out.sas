/* OUTPUT statistic names and ARRAY members (SAS 9.4 runs):
   - PROC MEANS `n=n` with two VAR variables names the first variable's
     statistic only; names past the last variable are ignored; a numbered
     range `m1-m2` stands for its members;
   - PROC UNIVARIATE `mean=m1-m3` the same (the third name is ignored with
     two variables); its OUTPUT columns follow the statistic order;
   - `array q k1-k3;` without a dimension sizes the array from its members.
   Invented data. Expected output: SAS 9.4 listing of this program. */
options nocenter ls=100 ps=max nodate nonumber;
data a;
  input x y k1 k2 k3;
  datalines;
1 10 1 2 3
2 20 4 5 6
6 30 7 8 9
;
run;
proc means data=a noprint;
  var x y;
  output out=o1 n=n mean=m1;
run;
proc means data=a noprint;
  var x y;
  output out=o2 max=mx std=s1 s2 s3 mean=m1-m2;
run;
proc univariate data=a noprint;
  var x y;
  output out=u1 mean=m1-m3 n=n1;
run;
proc univariate data=a noprint;
  var x y;
  output out=u2 max=mx std=s1 s2 n=n1 n2 n3;
run;
data _null_;
  file print;
  set a end=last;
  array q k1-k3;
  array r x y;
  array c $ cc;
  cc = 'z';
  t = q[1] + q[3] + r[2] + dim(q) + dim(r);
  dc = dim(c);
  e = c[1];
  put t= dc= e=;
  if last then do;
    set o1;
    put 'o1 ' n= m1=;
    set o2;
    put 'o2 ' mx= s1= s2= m1= m2=;
    set u1;
    put 'u1 ' n1= m1= m2=;
    set u2;
    put 'u2 ' n1= n2= s1= s2= mx=;
  end;
run;
