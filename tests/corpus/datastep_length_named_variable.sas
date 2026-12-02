/* A variable NAMED Length (or Attrib) is an ordinary assignment target:
   `Length = expr;` is not a LENGTH statement. The Base SAS 9.4 Procedures
   Guide: Statistical Procedures examples 4.15, 4.20, 4.21 and 4.23 analyse a
   variable called Length. The LENGTH pre-scan used to spin forever on the
   `=` token, so the step never ran. */
options nodate nonumber;
data c;
  length Lot $5;
  do i = 1 to 2;
    Lot = cats('Lot', i);
    Length = 0.9 + i;
    Attrib = Length * 2;
    output;
  end;
run;
proc print data=c; run;
