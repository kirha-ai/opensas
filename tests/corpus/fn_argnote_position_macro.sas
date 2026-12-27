/* NOTE-fnargnoteposition: once the macro processor has changed the program,
   opensas no longer knows source lines and columns, so the invalid-argument
   NOTEs keep their short text (no values, no place) instead of printing a
   wrong place. SAS prints a place here too: known difference. */
%let v = abc;
data _null_;
  a = input("&v", 4.);
  a = mort(100000, 500, 0.10, .);
  c = ksubstr('abc', 5);
  length h $5; h = substr('abc', 9, 1);
run;
