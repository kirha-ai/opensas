/* GAP-fmtwidthmisc: a rejected width in the PUT function's format is the
   same compile-time ERROR 29-185 as in the PUT statement (SAS 9.4 M9): the
   step does not run.
   expect-rc: 1 */
data ok;
  y = put(1, hour2.);
  put 'GOOD STEP ' y=;
run;
data a2;
  x = 1;
  if x > 0 then y = put(x, hour1.);
  put 'BAD STEP RAN ' y=;
run;
