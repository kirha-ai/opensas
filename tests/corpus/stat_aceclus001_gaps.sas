/* expect-rc: 2
 * STAT-ACECLUS-001: valid ACECLUS features not implemented by this ticket
 * fail visibly (D-009 rc 2) with no listing, and documented user errors are
 * diagnosed (missing PROPORTION=/THRESHOLD=, P=0). Invented data.
 */
options nosyntaxcheck;
data pts; input x y f @@; datalines;
1 2 1 2 3 2 3 3 1 2 1 1 5 4 2 6 6 1 5 5 3 7 4 1 9 1 2 8 2 1 9 3 1 10 2 2
;
proc aceclus data=pts p=.1; var x y; freq f; weight f; run;
proc aceclus data=pts threshold=0.5; var x y; run;
proc aceclus data=pts p=.1 n=1; var x y; run;
proc aceclus data=pts p=.1 initial=identity; var x y; run;
proc aceclus data=pts p=.1 method=count; var x y; run;
proc aceclus data=pts p=.1 metric=diagonal; var x y; run;
proc aceclus data=pts p=.1 absolute; var x y; run;
proc aceclus data=pts p=.1 pp; var x y; run;
proc aceclus data=pts; var x y; run;
proc aceclus data=pts p=0; var x y; run;
proc aceclus data=pts p=.1; var x z; run;
data lab; set pts; label x = 'Length X'; run;
proc aceclus data=lab p=.1; var x y; run;
proc aceclus data=pts p=.1 converge=0; var x y; run;
