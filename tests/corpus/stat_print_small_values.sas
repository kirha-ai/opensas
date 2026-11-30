/* STAT-PRINT-001: PROC PRINT column format of unformatted numeric columns
   whose values are all below 0.1, or that hold tiny values next to larger
   ones. Invented data; every printed token matches a batched SAS 9.4 run of
   these same steps (spacing is opensas's own). Rules: cap 6 decimals when
   the largest |value| is below 0.1, 9 below 0.01; the leading zero only when
   the largest |value| is at least 0.01 or the cell fits; a nonzero |value|
   below 1E-6 and below 10**-cap is ignored and prints in the column format. */
options nodate nonumber nocenter linesize=250 pagesize=max;
data a; input p1-p12; datalines;
0.0005 0.00012 0.5 0.25 0.001 0.0099 0.01 0.000001234 -0.0123 -0.002 0.012345678 0.099999
0.0003 0.0009 0.3333333 0.05 0.001 0.001 0.002 0.00005 0.009 0.001 0.05 0.0001
;
run;
title 'A'; proc print data=a noobs; run;
data b; input q4 q6 q7 q8 q9 q10 q11 q12; datalines;
1e-9 1.5e-8 0.00000123 1e-5 -1e-7 12345678901 1e11 0.5
0.5 0.01 0.0000005 0.00002 0.001 1.5 0.001 1e-12
;
run;
title 'B'; proc print data=b noobs; run;
data c; input r1-r12; datalines;
0.009261697 0.00012345678 5e-7 8e-8 -1e-7 0.0123456789 -0.0099 0.000987654321 0.05 3e-8 -0.00001 0.0000123456789
0.009261697 0.0001 0.5 0.5 0.5 0.0001 0.001 0.0005 -3e-8 0.25 0.00002 0.001
;
run;
title 'C'; proc print data=c noobs; run;
data d; pb=0.0092616968; P_LRCHI=0.0958909671; run;
title 'D'; proc print data=d; run;
