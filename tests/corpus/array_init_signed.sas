/* GAP-arrayinitneg: in an ARRAY or RETAIN initial-value list a sign starts
   the next value, it is not an operator. `array a[2] _temporary_ (1 -2);`
   failed with "An expression is not a valid initial value".
   Expected lines are the SAS 9.4 log (run of 2026-12-02). */
data _null_; array a[2] _temporary_ (1 -2); x=a[1]; y=a[2]; put x= y=; run;
data _null_; array a[4] (1 -2 +3 -.5); put a1= a2= a3= a4=; run;
data _null_; array a[4] (1, -2, 3 -4); put a1= a2= a3= a4=; run;
data _null_; array a[4] (2*-1 2*5); put a1= a2= a3= a4=; run;
data _null_; retain p q r (7 -8 +9); put p= q= r=; run;
