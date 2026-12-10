/* FEAT-infileobslinesize: INFILE OBS=n caps the records read (the last record
   number, absolute 1-based); LINESIZE=n (alias LS=n) truncates each record to
   n columns of an external file — SAS 9.4 accepts 10..32767 and ignores it
   for DATALINES, whose card image is read whole (BUG-pathnamefileref). */
data capped;
  infile datalines obs=2;
  input x;
datalines;
10
20
30
;
run;
proc print data=capped noobs; run;

data trunc;
  infile datalines ls=10;
  input s $ 1-14;
datalines;
abcdefghijklmn
xy
;
run;
proc print data=trunc noobs; run;
