/* FEAT-base-stat-graphics: the STATREF= "k STD" lines of HISTOGRAM follow the
 * PROC statement's VARDEF= divisor. Reference values are the HRefValue column
 * of ODS OUTPUT Histogram= on SAS 9.4M9 for the same steps:
 *  1. VARDEF=N:              9.40099245871242 and 5.35632195246197
 *  2. VARDEF=WGT (no WEIGHT): the same two values
 *  3. VARDEF=WDF (no WEIGHT): the n-1 values 9.46444695225444, 5.32459470569096
 *  4. VARDEF=N with FREQ:    9.22448899346559 and 5.43434641235812
 *  5. default with FREQ:     9.25370108209327 and 5.41974036804428
 *  6. VARDEF=N with CLASS:   7.24383758494466, 4.79171757116404 and
 *                            9.30635019470604, 7.04682490264698
 * Invented data. */
options nodate nonumber;
ods listing gpath="%sysfunc(pathname(work))";
data d; input g $ h $ x @@; u=mod(_n_,3)+1; datalines;
a u 4.1 a u 5.3 a u 6.0 a v 5.5 a v 7.2 a v 6.1 a u 4.9 a v 5.8 a u 5.1 a v 6.6
b u 6.4 b u 7.9 b u 8.3 b v 7.1 b v 9.0 b v 8.8 b u 7.5 b v 8.1 b u 6.9 b v 7.7
a u 5.1 b v 8.1
;
ods graphics on;
proc univariate data=d noprint vardef=n; var x; histogram x / statref=2 std -1 std; run;
proc univariate data=d noprint vardef=wgt; var x; histogram x / statref=2 std -1 std; run;
proc univariate data=d noprint vardef=wdf; var x; histogram x / statref=2 std -1 std; run;
proc univariate data=d noprint vardef=n; freq u; var x; histogram x / statref=2 std -1 std; run;
proc univariate data=d noprint; freq u; var x; histogram x / statref=2 std -1 std; run;
proc univariate data=d noprint vardef=n; class g; var x; histogram x / statref=2 std -1 std; run;
