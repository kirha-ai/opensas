/* BUG-print0obssum: a 0-observation input must NOT emit a phantom SUM grand
   total (`= 0`) — SAS prints no table at all (only a "No observations" NOTE),
   and so does opensas: no header, no total line, no naked BY `=`/`0` (real SAS
   9.4 M9 listing is empty for all three steps). A non-empty PRINT+SUM is
   unchanged. */
data empty;
  input g x;
  datalines;
;
run;

proc print data=empty; sum x; run;

proc print data=empty; by g; sum x; run;

proc print data=empty; run;

data full;
  input g x;
  datalines;
1 10
2 20
;
run;

proc print data=full; sum x; run;
