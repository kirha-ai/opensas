/* PROC REPORT column headers (SAS 9.4 runs, invented data): a column's header
   is the DEFINE label, else the data set variable's LABEL, else its name; an
   alias column with no DEFINE uses the variable's label too. */
data d;
  length grp $4;
  input grp $ val w;
  label val='Amount' w='Weight';
  datalines;
a 1 10
b 2 20
;
run;
proc report data=d nowd; column grp val w; run;
proc report data=d nowd; column grp val w; define w / 'Kg'; run;
proc report data=d nowd; column grp val val=v2; define grp / group; run;
