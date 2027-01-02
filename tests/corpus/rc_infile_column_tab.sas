/* FEAT-infilecolumn: a read where opensas leaves the input pointer somewhere
   real SAS 9.4 M9 does not (an older divergence in the VALUE read, not in
   COLUMN= itself). With a COLUMN= variable the wrong column would be silent,
   so it is a named gap: the step stops with an ERROR, the run exits 2 (D-009).
   Here: a tab is data to SAS list input — `ab<TAB>cd` is ONE value and
   COLUMN= is 6; opensas splits the value at the tab.
   expect-rc: 2 */
filename t temp;
data _null_; file t; put 'ab' '09'x 'cd'; run;
data _null_; infile t column=c truncover; input a $ @; put c=; run;
