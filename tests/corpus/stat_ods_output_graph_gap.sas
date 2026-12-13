/* expect-rc: 2
 * GAP-graphodsoutput: an ODS OUTPUT request for a graph that the step draws but
 * whose data set opensas does not produce (here the UNIVARIATE CDFPlot) fails
 * visibly after the SAS not-created warning; SAS would create the data set.
 * Invented data.
 */
data d;
  do i = 1 to 12;
    x = mod(i*7, 11) + i/4;
    output;
  end;
run;
ods graphics on;
ods output CDFPlot=cdf;
proc univariate data=d noprint;
  cdfplot x;
run;
