/* PROC MEANS/SUMMARY OUTPUT OUT= rows follow the CLASS level order of the
   listing (SAS 9.4 runs; means_class_order_opts.sas): ORDER=FREQ ranks each
   CLASS variable by its own frequency, ties in data order, within the BY
   group; CLASS `/ ORDER= DESCENDING` override the procedure's ORDER= for
   that statement's variables; DESCENDING has no effect under FREQ; the
   procedure's DESCENDING lists the _TYPE_ values high to low, also with no
   statistic named; TYPES and WAYS together request the union of their
   types. Invented data. Expected output: SAS 9.4 listing of this program. */
options nocenter ls=100 ps=max nodate nonumber;
data b;
  input g $ h x k;
  datalines;
c 2 5 1
c 1 3 1
a 1 4 1
a 1 6 2
z 2 2 2
z 2 7 2
z 3 1 2
a 3 8 2
c 3 9 2
q 3 2 2
;
run;
data v;
  input h x;
  datalines;
10 1
9 2
100 3
-1 4
. 5
9 6
;
run;
proc means data=b noprint order=freq;
  class g h;
  var x;
  output out=o1 n=n;
run;
proc means data=b noprint descending;
  class g h / order=freq descending;
  var x;
  output out=o2 n=n;
run;
proc means data=b noprint descending;
  class g / descending;
  class h / order=data;
  var x;
  types g h g*h;
  output out=o3 n=n;
run;
proc means data=b noprint order=freq;
  class g / order=data descending;
  class h;
  var x;
  output out=o4 n=n;
run;
proc means data=b noprint;
  class g h;
  types h;
  ways 2;
  var x;
  output out=o5 n=n;
run;
proc summary data=b;
  by k;
  class g / order=freq;
  var x;
  output out=o6 n=n;
run;
proc means data=v noprint missing;
  class h / order=formatted descending;
  var x;
  output out=o7 n=n;
run;
proc means data=b noprint descending order=data;
  class g h;
  var x;
  output out=o8;
run;
data _null_;
  set o1(in=i1) o2(in=i2) o3(in=i3) o4(in=i4) o5(in=i5) o6(in=i6) o7(in=i7) o8(in=i8);
  file print;
  t = i1 + 2*i2 + 3*i3 + 4*i4 + 5*i5 + 6*i6 + 7*i7 + 8*i8;
  if t < 8 then put t 2. k 3. +1 g $2. h 5. _type_ 3. _freq_ 4. n 4.;
  else put t 2. g $3. h 4. _type_ 3. _freq_ 4. +1 _stat_ $5. x best10.;
run;
