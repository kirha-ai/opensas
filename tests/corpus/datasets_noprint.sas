/* GH#66 ISS-datasetsnowarn: NOPRINT on the PROC DATASETS statement is accepted
   (status 0). It suppresses the CONTENTS statement's listing for the step; it
   does not silence DELETE's not-found NOTE (NOWARN does that), and members
   are still deleted.
   Previously: "PROC DATASETS: option noprint is not supported", rc 2. */
data tmp_1 tmp_2 keep3; v = 1; run;
proc datasets lib=work nolist noprint;
  delete tmp_: nosuch;
quit;
proc datasets lib=work nolist noprint;
  contents data=keep3;
quit;
data _null_;
  file print;
  t1 = exist('tmp_1');
  t2 = exist('tmp_2');
  k = exist('keep3');
  put t1= t2= k=;
run;
