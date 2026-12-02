/* Exact requests on tables whose counts exceed the 32-bit range. SAS 9.4 M9
   reports a fractional table as noninteger whatever its total, and refuses
   exact odds ratio limits when a row or column sum exceeds 2147483647. In both
   cases the step continues and the other statistics print. */
options nodate nonumber linesize=120 pagesize=max nostimer nofullstimer;
data fractional;
  input r c n;
  datalines;
1 1 5000000000.5
1 2 3
2 1 2
2 2 4
;
run;
proc freq data=fractional;
  weight n;
  tables r*c / norow nocol nopercent;
  exact fisher;
run;
proc freq data=fractional;
  weight n;
  tables r / binomial;
  exact binomial;
run;

data whole;
  input r c n;
  datalines;
1 1 5000000000
1 2 3
2 1 2
2 2 4
;
run;
proc freq data=whole;
  weight n;
  tables r*c / norow nocol nopercent;
  exact or;
run;
