/* STAT-NAMERANGE-001: PROC PRINT VAR/ID and PROC MEANS VAR name range lists
 * in data set order. Expected = SAS 9.4 run of this exact program
 * (whitespace-tokenized). Invented data.
 */
options nodate nonumber nocenter;
data one; x=1; a=5; c='k'; y=2; z=9; run;
proc print data=one noobs; var a--y; title 'P1 print'; run;
proc print data=one noobs; var a-numeric-z; id c--c; title 'P2 print numeric id'; run;
proc means data=one n sum; var x-numeric-z; title 'P3 means'; run;
proc means data=one n sum; var y--z; title 'P4 means'; run;
