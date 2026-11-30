/* BUG-comparecriterion + BUG-compareout: CRITERION=/METHOD= fuzz the numeric
   equality judgement; OUT=/OUTDIF materialize the comparison as a dataset for
   downstream QC steps. GH#68: without METHOD=/CRITERION= SAS 9.4 compares
   EXACTLY (Method=EXACT in its report header). */
data b;
  input id x;
  datalines;
1 1.0000001
2 2.5
;
run;
data c;
  input id x;
  datalines;
1 1.0000002
2 2.500000000001
;
run;
/* |1.0000001-1.0000002|=1e-7 <= 0.01 (absolute) and 1e-12 <= 0.01 → EQUAL. */
proc compare base=b compare=c criterion=0.01 method=absolute;
  id id;
run;
/* No CRITERION=: the comparison is exact, so SAS 9.4 reports "Total Number of
   Values which Compare Unequal: 2" - both the 1e-7 diff on obs 1 and the 1e-12
   diff on obs 2. OUTDIF writes the base-compare DIF rows. */
proc compare base=b compare=c out=d outdif;
  id id;
run;
proc print data=d;
run;
