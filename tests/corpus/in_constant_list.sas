/* An IN list holds constants: signed numbers, strings, dates, missing values
   and M:N ranges, separated by commas or blanks. A DATA step may instead name
   one array. */
data _null_;
  array a{3} (1 2 3);
  array c{2} $ ("u" "v");
  x = 2; m = .a; d = "01jan2020"d;
  f1 = x in (1, 2); f2 = x in (1 2 3); f3 = x in (1:3, 5); f4 = x not in (7 8);
  f5 = x in (-1, ., +2); f6 = m in (., .a); f7 = d in ("01jan2020"d, 0);
  g1 = x in a; g2 = x not in a; g3 = "v" in c; g4 = "vx" in: c;
  y = -2; h1 = y in (1 -2); h2 = y in (- 2); h3 = -1 in (-2:0);
  put f1= f2= f3= f4= f5= f6= f7=;
  put g1= g2= g3= g4= h1= h2= h3=;
run;
data d;
  do x = 1 to 4; output; end;
run;
data _null_; set d; where x in (2:3); put "where " x=; run;
data _null_; set d(where=(x in (1 -2, 4))); put "option " x=; run;
proc sql;
  create table o as select x from d where x in (1, 3);
quit;
data _null_; set o; put "sql " x=; run;
