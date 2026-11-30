/* expect-rc: 1 */
/* PROC FREQ diagnoses the FINAL P=, MARGIN= and NULL= values of every table
   request, in the order BINOMIAL, RISKDIFF, RELRISK, and reports all errors
   of all TABLES statements before the step stops. The log below is the real
   SAS 9.4 log for this program (Base SAS 9.4 Procedures Guide: Statistical
   Procedures pp. 104-105 BINOMIAL, pp. 150-158 RELRISK and RISKDIFF).
   opensas used to stop at the first error. */
options nodate nonumber;
data d; do g=1,2; do i=1 to 4; input r c w @@; output; end; end; drop i; datalines;
1 1 12 1 2 8 2 1 5 2 2 25 1 1 12 1 2 8 2 1 5 2 2 25
;
run;
proc freq data=d;
  weight w;
  tables r r*c / riskdiff(noninf margin=0 equal(null=-100)) relrisk(noninf margin=0 equal(null=0)) binomial(noninf margin=0 p=0);
  tables c*r / relrisk(noninf sup equiv margin=1.2) riskdiff(equiv margin=(-150,20)) binomial(margin=(.3,.1) p=30);
run;
