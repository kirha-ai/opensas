/* SAS Studio: distinguish an invalid count from a valid word number
   beyond the end. CALL SCANQ accepts zero; CALL SCAN does not.
   A count outside the signed 32-bit range leaves position and length
   unchanged and sets only _ERROR_. */
data _null_;
  input n;
  p=99; l=99;
  call scan('aa bb',n,p,l);
  put 'SCAN ' n= p= l= _error_=;
  _error_=0;
  p=99; l=99;
  call scanq('aa bb',n,p,l);
  put 'SCANQ ' n= p= l= _error_=;
  _error_=0;
  datalines;
1
-1
3
0
.
1.9
-0.5
-2147483648
2147483647
-2147483649
2147483648
2
;
run;

/* LAG must see the comma on an invalid call so the next valid call
   finds bb|ccc rather than ccc. Each call has its own queue. */
data _null_;
  input n sep $;
  call scan('a,bb|ccc',n,p,l,lag(sep));
  _error_=0;
  call scanq('a,bb|ccc',n,q,m,lag(sep));
  _error_=0;
  if n=2 then put 'LAG ' _n_= p= l= q= m=;
  datalines;
1 |
0 ,
2 |
1.9 ,
2 |
;
run;
