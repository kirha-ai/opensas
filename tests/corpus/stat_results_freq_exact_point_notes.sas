/* expect-rc: 1 — PROC FREQ EXACT: POINT and MIDP next to requests that have no such
   p-value. Beside a test that has it, SAS 9.4 M9 writes one NOTE for each
   option and each of OR, RELRISK, RISKDIFF, BARNARD and EQOR ("The MIDP
   option is not available with the RELRISK option in the EXACT statement.");
   the OR note is not written when RELRISK is requested as well. A lone
   BARNARD or EQOR request with POINT or MIDP is an ERROR that stops the
   step (the last step here). Messages of real SAS 9.4 M9 logs, eight
   steps. Invented counts. */
options nodate nonumber;
ods graphics off;
data t; input a b s n @@; datalines;
1 1 1 5 1 2 1 3 2 1 1 2 2 2 1 6 1 1 2 4 1 2 2 4 2 1 2 3 2 2 2 5
;
proc freq data=t; weight n; tables a*b / noprint; exact fisher or / midp; run;
proc freq data=t; weight n; tables a*b / noprint; exact fisher or relrisk / midp; run;
proc freq data=t; weight n; tables a*b / noprint; exact fisher or relrisk riskdiff / point midp; run;
proc freq data=t; weight n; tables a*b / noprint; exact fisher barnard / point; run;
proc freq data=t; weight n; tables s*a*b / noprint; exact comor eqor or / midp; run;
proc freq data=t; weight n; tables a*b / noprint; exact fisher / point midp; run;
proc freq data=t; weight n; tables s*a*b / noprint; exact eqor / point; run;
