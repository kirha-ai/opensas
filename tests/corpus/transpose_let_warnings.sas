/* expect-rc: 1
   SAS 9.4 M9 warns once per overwrite, even on the third occurrence.
   Reusing a name across BY groups is fine. Missing IDs are skipped. */
data have;
  input g $ k $ v;
  datalines;
A X 10
A X 20
A X 30
A Y 40
A Y 50
B X 60
B X 70
C . 80
C . 90
;
run;
proc transpose data=have out=grouped prefix=p let;
  by g; id k; var v;
run;
%put GROUPED_STATUS=&syserr;
data _null_; set grouped; put 'GROUPED ' (_all_)(=); run;

proc transpose data=have out=plain prefix=p let;
  where g='B'; id k; var v;
run;
%put PLAIN_STATUS=&syserr;
data _null_; set plain; put 'PLAIN ' (_all_)(=); run;
