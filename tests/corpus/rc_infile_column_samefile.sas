/* FEAT-infilecolumn: a read where opensas leaves the input pointer somewhere
   real SAS 9.4 M9 does not (an older divergence in the VALUE read, not in
   COLUMN= itself). With a COLUMN= variable the wrong column would be silent,
   so it is a named gap: the step stops with an ERROR, the run exits 2 (D-009).
   Here: a second INFILE naming the same file keeps reading at the same
   pointer and keeps setting the first statement's COLUMN= variable (SAS:
   a=ab, b=<TAB>c, c=5); opensas reads each INFILE statement with its own
   options and cursor.
   expect-rc: 2 */
filename t temp;
data _null_; file t; put 'ab' '09'x 'cd'; run;
data _null_;
  infile t column=c truncover;
  input a $2. @;
  infile t;
  input b $2. @;
  put c= a= b=;
run;
