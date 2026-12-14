/* GH#66 ISS-datasetsnowarn (log alignment): a DELETE of a member or a `pfx:`
   family that does not exist is a NOTE in SAS 9.4, not a WARNING —
     NOTE: The file WORK.NOSUCH (memtype=DATA) was not found, but appears on a
           DELETE statement.
   — the remaining names on the statement are still deleted and the step ends
   with status 0. Previously opensas logged two WARNING lines in its own
   wording. */
data tmp_1 tmp_2 real1; v = 1; run;
proc datasets lib=work nolist;
  delete tmp_: missing_prefix_: nosuch real1;
quit;
data _null_;
  file print;
  t1 = exist('tmp_1');
  t2 = exist('tmp_2');
  r1 = exist('real1');
  put t1= t2= r1=;
run;
