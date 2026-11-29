/* expect-rc: 2
 * STAT-HP-001: format paths that stay loud D-009 gaps in PROC HPREG.
 * (The PROC HPPRINCOMP formatted-BY step left this file under
 * STAT-HPPRINCOMP-001: SAS 9.4 prints "g=1.0" for `format g 5.1` and groups
 * by the formatted value; verified in stat_hpprincomp001_boundaries.sas.)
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
