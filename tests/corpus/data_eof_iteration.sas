/* BUG-eofiteration: an INPUT-driven DATA step runs the statements before the
   INPUT that finds end of file once more (with _N_ advanced and retained and
   sum-statement values carried), then stops there without writing that
   observation. An OUTPUT before the INPUT has already written. An iteration
   that executes no INPUT ends the step after its output ("DATA STEP stopped
   due to looping"). INFILE END= changes only when an INPUT reads. */
data a;
  retain r 0;
  s + 1;
  put 'A pre ' _n_= s= r=;
  input x;
  r + x;
datalines;
1
2
;
data _null_; if 0 then set a nobs=n; put 'A obs ' n=; stop; run;

data f;
  x = 1;
  output;
  input y;
datalines;
5
6
;
data _null_; if 0 then set f nobs=n; put 'F obs ' n=; stop; run;

data loop;
  n + 1;
  if n <= 2 then input x;
  put 'LOOP ' n= x=;
datalines;
1
2
3
;
data _null_; if 0 then set loop nobs=n; put 'LOOP obs ' n=; stop; run;

data _null_;
  put 'HOLD pre ' _n_=;
  input x @@;
datalines;
1 2
3
;

data empty;
  put 'EMPTY pre ' _n_=;
  input x;
datalines;
;
data _null_; if 0 then set empty nobs=n; put 'EMPTY obs ' n=; stop; run;

filename fa temp;
filename fb temp;
data _null_; file fa; put '1'; put '2'; put '3'; run;
data _null_; file fb; put '10'; put '20'; put '30'; put '40'; run;
data _null_;
  infile fa end=e;
  put 'END pre ' _n_= e=;
  input z;
  put 'END post ' z= e=;
run;
data two;
  put 'TWO pre ' _n_=;
  infile fb;
  input b;
  infile fa;
  input a;
run;
data _null_; if 0 then set two nobs=n; put 'TWO obs ' n=; stop; run;
