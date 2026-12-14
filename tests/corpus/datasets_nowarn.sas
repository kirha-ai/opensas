/* GH#66 ISS-datasetsnowarn: NOWARN on the PROC DATASETS statement. With it a
   DELETE of names that do not exist (a member or a `pfx:` family) is silent —
   no "was not found, but appears on a DELETE statement" NOTE — the existing
   members are deleted and the step ends with status 0. A CHANGE of a missing
   member is skipped without an error and the rest of the statement and step still run.
   Previously: "PROC DATASETS: option nowarn is not supported", rc 2. */
data tmp_1 tmp_2 keep1 real2; v = 1; run;
proc datasets lib=work nolist nowarn;
  delete tmp_: missing_prefix_: nosuch;
quit;
data _null_;
  file print;
  t1 = exist('tmp_1');
  t2 = exist('tmp_2');
  k = exist('keep1');
  put t1= t2= k=;
run;
proc datasets lib=work nolist nowarn;
  change nosuch=other keep1=kept1;
  delete real2;
quit;
data _null_;
  file print;
  k1 = exist('kept1');
  o = exist('other');
  r2 = exist('real2');
  put k1= o= r2=;
run;
