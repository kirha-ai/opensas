/* GAP-fmtwidthmisc (SAS 9.4 M9):
   - PUT(source, format. -L|-C|-R) moves the formatted field's blanks: -L
     left-aligns, -R right-aligns, -C centres (an odd blank goes right); a
     bare w.d spec takes the modifier too (`7.1 -c` is not a subtraction).
   - KSUBSTR / KSUBSTRB pick the same bytes as SUBSTR on single-byte text; a
     position outside the string is blank with a NOTE, a length past the end
     keeps the remainder with a NOTE, a length below 1 is blank with an ERROR
     (the step runs on).
   - A user format whose label is a width-less nested built-in (`[best.]`)
     is 40 long: PUT with it makes a 40-byte variable.
   expect-rc: 1 */
proc format;
  value nbe 1=[best.] 2='abc';
  value nbg 1='x' other=[best.];
run;
data lens;
  x = 12.25;
  s1 = '[' || put(x, best12. -l) || ']';
  s2 = '[' || put(x, best12. -c) || ']';
  s3 = '[' || put(x, best12. -r) || ']';
  s4 = '[' || put(x, 7.1 -c) || ']';
  s5 = '[' || put('ab', $5. -r) || ']';
  s6 = '[' || put('ab', $5. -C) || ']';
  put s1= s2= s3= s4= s5= s6=;
  length v $8;
  v = 'abcdef';
  k1 = ksubstr(v, 2, 3); k2 = ksubstrb(v, 2, 3); k3 = ksubstr(v, 4); k4 = ksubstrb(v, 5);
  put k1= k2= k3= k4=;
  k5 = ksubstr('abc', 5); k6 = ksubstrb('abc', 0); k7 = ksubstr('abc', 2, 5); k8 = ksubstr('abc', 2, -1);
  put k5= k6= k7= k8=;
  d = put(1, nbe.);
  g = put(1, nbg.);
  ld = vlength(d); lg = vlength(g);
  put ld= lg=;
  keep d g;
run;
proc contents data=lens varnum noprint out=c(keep=name length); run;
data _null_; set c; put name= length=; run;
