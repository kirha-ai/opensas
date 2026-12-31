/* FEAT-infilecolumn: a read where opensas leaves the input pointer somewhere
   real SAS 9.4 M9 does not (an older divergence in the VALUE read, not in
   COLUMN= itself). With a COLUMN= variable the wrong column would be silent,
   so it is a named gap: the step stops with an ERROR, the run exits 2 (D-009).
   Here: a date informat reads the w columns AT the pointer — SAS reads
   `A  01JAN2020` with `id $ dt date9.` as dt=. and COLUMN= 12; opensas
   skips the blank and reads the date.
   expect-rc: 2 */
filename d temp;
data _null_; file d; put 'A  01JAN2020 7'; run;
data _null_; infile d column=c truncover; input id $ dt date9. @; put c=; run;
