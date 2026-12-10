/* BUG-infilelrecl: an external record longer than the LRECL is truncated to
   it — INFILE LRECL=, the FILENAME LRECL= of the fileref, else the LRECL
   system option (default 32767). The truncated record is what INPUT,
   _INFILE_ and LENGTH= see, under every overflow mode. PAD blank-pads a
   shorter record out to the LRECL. FLOWOVER moves to the next record once
   and reads the field there even when that record is short too. */
filename t temp;
data _null_;
  file t;
  length s $10;
  s = 'ab';
  put 'abcdefghij';
  put s $char10.;
  put;
  put 'abcdefghijklmnop';
  put '1 2 3 4 5 6';
run;

/* LRECL= under each overflow mode, list and column input */
data _null_; infile t lrecl=5; input x $10.; put 'flowover ' x=; run;
data _null_; infile t lrecl=5 truncover; input x $10.; put 'truncover ' x=; run;
data _null_; infile t lrecl=5 missover; input x $10.; put 'missover ' x=; run;
data _null_; infile t lrecl=5; input x $ y $; put 'list ' x= y=; run;
data _null_; infile t lrecl=5 truncover; input x $ 3-8; put 'column ' x=; run;

/* _INFILE_ and LENGTH= hold the truncated record */
data _null_;
  infile t lrecl=5 length=l;
  input;
  n = lengthc(_infile_);
  put '[' _infile_ '] ' l= n=;
run;

/* LENGTH= counts trailing blanks, is 0 for an empty record and before the
   first INPUT, carries over into the next iteration and is not written out */
data len;
  infile t length=l;
  if _n_ <= 5 then put 'before ' l=;
  input;
  put 'after ' l=;
  k = l;
run;
data _null_; set len; put _all_; run;

/* PAD: the record reads as blank-padded to the LRECL (default 32767) */
data _null_;
  infile t lrecl=8 pad length=l;
  input;
  n = lengthc(_infile_);
  put 'pad [' _infile_ '] ' l= n=;
run;
data _null_;
  infile t pad length=l;
  input;
  n = lengthc(_infile_);
  put 'default pad ' l= n=;
run;
data _null_; infile t lrecl=4 pad missover; input x $ y $; put 'pad list ' x= y=; run;

/* FILENAME LRECL= applies to INFILE; an INFILE LRECL= wins over it */
filename u temp lrecl=4;
data _null_;
  file u lrecl=100;
  put 'abcdefghij';
  put 'abc';
run;
data _null_; infile u truncover; input x $10.; put 'filename ' x=; run;
data _null_; infile u lrecl=6 truncover; input x $10.; put 'override ' x=; run;

/* OPTIONS LRECL= is the default for INFILE and for FILE */
filename v temp;
options lrecl=6;
data _null_; infile t truncover; input x $20.; put 'option ' x=; run;
data _null_; file v; put 'abcdefghij'; run;
options lrecl=32767;
data _null_; infile v length=l; input; put 'option file [' _infile_ '] ' l=; run;

/* the default LRECL is 32767; a larger INFILE LRECL= reads more */
data _null_;
  file t lrecl=40000;
  length x $32767;
  x = repeat('z', 32766);
  put x $32767. 'yyyy';
  put 'short';
run;
data _null_; infile t length=l; input; n = lengthc(_infile_); put 'default ' l= n=; run;
data _null_; infile t lrecl=40000 length=l; input @32766 x $8.; put 'long ' l= x=; run;

/* FLOWOVER goes to the next record once, even onto a short or empty one */
data _null_;
  file t;
  put 'ab';
  put 'cd';
  put 'efghijklmnop';
  put 'abcde';
  put;
  put 'xyz';
run;
data _null_; infile t; input x $10.; put 'flow ' x=; run;
data _null_; infile t; input @2 x $10.; put 'flow at ' x=; run;
