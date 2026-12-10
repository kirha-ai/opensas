/* GAP-fmtwidthmisc: a rejected width in a FORMAT statement stops the step at
   compile time (SAS 9.4 M9: `format x percent3.;` is ERROR 29-185).
   expect-rc: 1 */
data ok;
  x = 0.5;
  format x percent4.;
  put 'GOOD STEP ' x;
run;
data a3;
  x = 0.5;
  format x percent3.;
  put 'BAD STEP RAN';
run;
