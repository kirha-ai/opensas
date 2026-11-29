/* STAT-ODSSEL-001 loud gaps: a procedure that does not route its ODS objects
   (PROC LOGISTIC) under an ODS SELECT list of names: it used to list nothing
   at rc 0; now its listing is held back with a loud gap. Invented data.
   expect-rc: 2 (D-009 gap) */
data e; input g c $ r n x; datalines;
1 a 3 10 1
1 b 5 12 2
1 a 7 11 3
1 b 2 9 4
;
ods select ParameterEstimates;
proc logistic data=e; model r/n = x; run;
