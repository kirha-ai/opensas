/* Notes PROC FREQ writes for P=, MARGIN= and NULL= values; the log below is
   the real SAS 9.4 log for this program. Percent conversions are noted once
   per step, "not used" and the RELRISK NONINF/SUP notes once per table
   request, and "EQUAL test does not use the MARGIN= value" once per step at
   the first table, with the BY-group trailer. */
options nodate nonumber;
data d; do g=1,2; do i=1 to 4; input r c w @@; output; end; end; drop i; datalines;
1 1 12 1 2 8 2 1 5 2 2 25 1 1 12 1 2 8 2 1 5 2 2 25
;
run;
proc freq data=d;
  by g;
  weight w;
  tables r*c r / binomial(margin=30 p=40) riskdiff(margin=20 equal(null=10)) relrisk(margin=.9) noprint;
  tables r*c / relrisk(noninf sup margin=1.1 equal) riskdiff(equal sup margin=5) noprint;
  tables c*r / riskdiff(equal noninf margin=(.5,20)) relrisk(equal noninf margin=(.8,1.3)) noprint;
run;
