/* GAP-fmtwidthmisc: an explicit format width SAS rejects is a compile-time
   ERROR 29-185 (SAS 9.4 M9: `put x percent3.;` — "Width specified for
   format PERCENT is invalid."): the step does not run, nothing it would
   PUT reaches the log, its data set gets no observation.
   expect-rc: 1 */
data ok;
  x = 0.5;
  put 'GOOD STEP ' x percent5.;
run;
data a1;
  x = 0.5;
  put 'BAD STEP RAN ' x percent3.;
run;
