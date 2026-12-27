/* NOTE-fnargnoteposition: an invalid-argument NOTE ends with the place of the
   call (the line, and the 1-based column of the function name) and, for most
   functions, shows the argument values: numbers as BEST12., character values
   quoted at their variable's length, the first 12 characters when longer.
   Every NOTE of the two DATA _NULL_ steps is SAS 9.4 M9's own line. In a
   WHERE expression and in PROC SQL SAS prints no place, so the short text
   stays there (SAS words those two differently). */
data _null_; a = input('abc', 4.); run; data _null_; b = input('abc', 4.); run;

data _null_;
  length s $12 e $1 long $200;
  s = "it's"; e = ''; long = repeat('abcdefghij', 19); third = 1/3;
  a = mort(-third, 1e15, 1.5e-7, ._);
  a = mort(1234567890123, 0.30000000000000004, 100*1.1, -0.000001);
  a = mort(100000, 500, 0.10, .);
  a = compound(-1000, ., 0.05, 12);
  n = inputn(s, '4.'); n = inputn('a"b', '4.'); n = inputn("it's", '4.');
  n = inputn(long, '4.');
  n = inputn(trim(s), '4.') + inputn(s||'x', '4.');
  n = inputn('abc', 'comma', 5);
  c = ksubstr('abc', 5);
	y = input(s, 4.) + INPUT (s, best.)
     + input(strip(s), 4.) + input(put(input(s, 4.), 4.), 4.);
  if input(s, 4.) > 0 then put 'never';
  select (input(s, 4.)); when (1) put 'one'; otherwise; end;
  z = ifn(1, input(s, 4.), 2); lbl: z = input(s, 4.);
  length h $5; h = substr('abc', 9, 1);
  substr(s, 20, 1) = 'x';
     substr(s, 2, 30) = 'x'; SUBSTR (s, 0) = 'y';
  call scan(long, 0, p, l);
  p = 99; l = 99; call scan('aa bb', 2147483648, p, l);
run;

data t; x = 'abc'; output; x = 'zz'; output; run;
data u; set t; where input(x, 4.) > 0; run;
proc sql; create table s as select input(x, 4.) as z from t; quit;
