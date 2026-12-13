/* BUG-printsumby: PROC PRINT SUM with BY. When a BY group ends, each BY level
   whose value changes there gets a subtotal line labelled with that BY
   variable (innermost first), only when that level's group has more than one
   observation and only up to the SUMBY level; a `-` rule precedes the
   subtotals, a `=` rule and the grand total follow the last group. The label
   sits in the Obs column, else the first column that is not summed (widened to
   fit). SUMBY without SUM sums every numeric non-BY, non-ID variable. PAGEBY
   and OPTIONS NOBYLINE start a new page (titles repeated). Without VAR, BY
   variables are not listed as columns. Checked against SAS 9.4 listings. */
data d;
  input g $ h $ k x y;
  datalines;
A P 1 1 10
A P 2 2 20
A Q 1 3 30
B P 1 4 40
B P 1 5 50
B Q 2 6 60
B Q 2 1007 70
;
title 'two BY variables';
proc print data=d; by g h; sum x; run;
title 'three BY variables, two SUM variables';
proc print data=d; by g h k; sum x y; run;
title 'SUMBY the outer level';
proc print data=d; by g h k; sum x; sumby g; run;
title 'NOOBS: label in the first column';
proc print data=d noobs; by g h; sum x; run;
title 'ID on a non-BY variable';
proc print data=d; by g h; id k; sum x; run;
title 'SUMBY without SUM';
proc print data=d; by g h; sumby g; run;
title 'format on the summed variable';
proc print data=d; by g h; sum x; format x comma8.1; run;
title 'PAGEBY';
proc print data=d; by g h; pageby g; sum x; run;

data e;
  input region $ visitnum k x;
  label region='Area Name';
  datalines;
A 1 1 1
A 1 2 2
A 2 1 3
A 2 1 3
B 1 1 4
B 1 1 .
C 1 1 .
C 1 2 .
;
title 'long BY names widen the Obs column; one-obs groups get no subtotal';
proc print data=e; by region visitnum; sum x; run;
title 'SUMLABEL uses the BY label, GRANDTOTAL_LABEL labels the grand total';
proc print data=e sumlabel grandtotal_label='All'; by region visitnum; sum x; run;
title 'SUMLABEL= text';
proc print data=e sumlabel='Tot' grandtotal_label='Grand Total'; by region visitnum; sum x; run;
title 'NOOBS: a numeric label column right-justifies';
proc print data=e noobs; by region visitnum; var k x; sum x; run;
title 'NOBYLINE: one page per BY group';
options nobyline;
proc print data=e; by region; var x; sum x; run;
options byline;
