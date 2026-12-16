/* GH#46: numeric LENGTH<8 stores the high N bytes of the 8-byte IEEE double
   (deliberate precision loss), and HEXw. with w>=16 shows the raw IEEE bytes.
   x8 has the default length 8 (full precision); x5/x4/x3 are truncated. The
   16.10 column shows the visible precision loss; hex16. shows the exact bytes. */
data a;
  length x5 5 x4 4 x3 3;
  x8 = 36.6;
  x5 = 36.6;
  x4 = 36.6;
  x3 = 36.6;
run;
data _null_;
  set a;
  put 'x8=' x8 16.10 ' hex=' x8 hex16.;
  put 'x5=' x5 16.10 ' hex=' x5 hex16.;
  put 'x4=' x4 16.10 ' hex=' x4 hex16.;
  put 'x3=' x3 16.10 ' hex=' x3 hex16.;
run;

/* Numeric widths affect the saved row, including explicit OUTPUT, without
   changing the value still used by the DATA step. */
data saved;
  array a{2} 4 x u;
  length wide 8;
  x=36.6;
  wide=36.6;
  keep_short=(x>=36.6);
  keep_wide=(wide>=36.6);
  put keep_short= keep_wide=;
  put 'during ' x= hex16.;
  if x>=36.6;
  output;
  put 'after ' x= hex16.;
run;
data _null_;
  set saved;
  put 'stored ' x= hex16.;
run;

/* Hash output writes rows separately from ordinary DATA step OUTPUT. */
data _null_;
  length v 4;
  declare hash h();
  h.defineKey('k');
  h.defineData('k','v');
  h.defineDone();
  k=1;
  v=36.6;
  h.add();
  rc=h.output(dataset:'saved_hash');
  put 'hash ' rc= v= hex16.;
run;
data _null_;
  set saved_hash;
  lv=vlength(v);
  put 'hash stored ' lv= v= hex16.;
run;
