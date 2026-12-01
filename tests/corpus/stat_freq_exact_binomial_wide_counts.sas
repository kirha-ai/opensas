/* EXACT BINOMIAL with a total above the 32-bit range. SAS 9.4 M9 computes the
   exact test and the Clopper-Pearson limits for n = 5000000009 (it needs about
   four minutes; the tail sum here visits only the terms near the observed
   count). A total whose tail would need more than 2**24 terms stops with a
   warning instead of running unbounded. */
options nodate nonumber linesize=120 pagesize=max nostimer nofullstimer;
data wide;
  input r n;
  datalines;
1 5000000003
2 6
;
run;
proc freq data=wide;
  weight n;
  tables r / binomial;
  exact binomial;
run;

data huge;
  input r n;
  datalines;
1 3000000000000000
2 3000000000000000
;
run;
proc freq data=huge;
  weight n;
  tables r / binomial(p=.4999999);
  exact binomial;
run;
