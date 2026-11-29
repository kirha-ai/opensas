/* expect-rc: 2
 * STAT-HP-001: format paths that stay loud D-009 gaps in PROC HPREG and
 * PROC HPPRINCOMP.
 * FMTLIBXML= needs an XML format stream, which SAS builds with the XML92
 * LIBNAME engine (pp.556-557), a Base engine opensas does not provide; and a
 * formatted BY variable's BY-line layout and CLASS levels whose formatted
 * value has leading blanks (right-aligned w. formats) are not verified.
 * Invented data.
 */
options nosyntaxcheck;
data d;
 input g y x;
 datalines;
1 1 1
1 2 2
1 4 3
2 3 1
2 5 2
2 8 3
;
run;
proc hpreg data=d fmtlibxml=myxml; model y=x; run;
proc hpreg data=d; by g; model y=x; format g 4.1; performance nthreads=1; run;
proc hpreg data=d; class g; model y=x g; format g 8.; performance nthreads=1; run;
proc hpprincomp data=d; by g; var x y; format g 4.1; performance nthreads=1; run;
