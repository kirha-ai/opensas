/* MARGIN= spellings real SAS 9.4 accepts, with the margins it prints:
   (.5,20) is converted as a pair to 0.005 and 0.2; MARGIN=.1,.2 is a pair;
   MARGIN=(.1) is a single value; a later MARGIN= or P= replaces an earlier
   invalid one; a single value after a pair replaces only the lower margin
   (RELRISK margins 1.2 and 1.3). opensas used to reject all but the last. */
options nodate nonumber;
data d; do g=1,2; do i=1 to 4; input r c w @@; output; end; end; drop i; datalines;
1 1 12 1 2 8 2 1 5 2 2 25 1 1 12 1 2 8 2 1 5 2 2 25
;
run;
proc freq data=d;
  weight w;
  tables r / binomial(equiv margin=(.5,20));
  tables c / binomial(equiv margin=.1,.2);
  tables r*c / riskdiff(equiv margin=(.5,20)) relrisk(equiv margin=(.8,1.3) margin=1.2);
  tables c*r / riskdiff(noninf margin=0 margin=(.1)) binomial(noninf margin=0 margin=.1 p=0 p=.4);
run;
