/* FEAT-infilecolumn: a read where opensas leaves the input pointer somewhere
   real SAS 9.4 M9 does not (an older divergence in the VALUE read, not in
   COLUMN= itself). With a COLUMN= variable the wrong column would be silent,
   so it is a named gap: the step stops with an ERROR, the run exits 2 (D-009).
   Here: under DSD, SAS reads `"ab"x,c` as the one value `"ab"x` and
   COLUMN= is 7; opensas ends the value at the closing quote.
   expect-rc: 2 */
filename q temp;
data _null_; file q; put '"ab"x,c,d'; run;
data _null_; infile q dsd column=c truncover; input a $ @; put c=; run;
