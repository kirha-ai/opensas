/* BUG-missingrender (GH#87 leftovers). Expected values measured on SAS 9.4
   (SAS Studio): VVALUE of an unformatted numeric is BEST12., right-aligned (12
   characters, the missing `.` included); HEXw./BINARYw. of a missing value write
   its character (`.`, `A`, `_`) right-aligned at every width, HEX16. included;
   PROC EXPORT writes a special missing as its letter (`A`), the ordinary missing
   as an empty field. */
data t; x=.; y=.A; z=.Z; w=._; v=5; p=3.14; output; run;
data _null_;
  set t;
  a = '[' || vvalue(x) || ']';
  b = '[' || vvalue(y) || ']';
  c = '[' || vvalue(v) || ']';
  d = '[' || vvalue(p) || ']';
  e = '[' || vvaluex('w') || ']';
  put a= b= c= d= e=;
  la = length(vvalue(p)); put la=;
  s1 = '[' || put(x,hex16.) || ']';
  s2 = '[' || put(y,hex16.) || ']';
  s3 = '[' || put(w,hex16.) || ']';
  s4 = '[' || put(z,hex16.) || ']';
  put s1= s2= s3= s4=;
  s5 = '[' || put(x,binary8.) || ']';
  s6 = '[' || put(y,binary8.) || ']';
  s7 = '[' || put(x,hex8.) || ']';
  s8 = '[' || put(x,octal8.) || ']';
  put s5= s6= s7= s8=;
run;
proc export data=t outfile="tests/corpus/includes/mrs_fixture.csv" dbms=csv replace; run;
data _null_;
  infile "tests/corpus/includes/mrs_fixture.csv";
  input;
  put _infile_;
run;
