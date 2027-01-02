/* A trailing @ holds the record only until the end of the iteration — for
   EVERY file the step reads, not just the one current when the iteration
   ends. The first file used to keep its held record, so `a` read the next
   FIELD of record 1 instead of record 2. Expected values: real SAS 9.4 M9
   run of this file (a=ab x=ab, then a=x x=x). */
filename u temp;
data _null_; file u; put 'ab,cde,f'; put 'x,,z'; run;
filename b temp;
data _null_; file b; put 'ab   cde f'; put ' x  yy'; put 'q'; run;
data _null_;
  file print;
  infile u dsd truncover;
  input a $ @;
  infile b truncover;
  input x $ @;
  put _n_= a= x=;
run;
