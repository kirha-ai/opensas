/* STAT-POWER-015: TWOSAMPLEWILCOXON parts that stay loud gaps (rc 2, no
   listing): identical distributions (SAS prints "No solution computed"),
   NBINS= lists, GROUPNS=, and a user error for bad distribution parameters
   (rc 1 class, still no listing).
   expect-rc: 2 */
options nosyntaxcheck;
proc power; twosamplewilcoxon vardist("a")=normal(0,1) vardist("b")=normal(0,1) variables="a"|"b" nbins=10 ntotal=100 power=.; run;
proc power; twosamplewilcoxon vardist("a")=normal(0,1) vardist("b")=normal(0.5,1) variables="a"|"b" nbins=10 20 ntotal=100 power=.; run;
proc power; twosamplewilcoxon vardist("a")=normal(0,1) vardist("b")=normal(0.5,1) variables="a"|"b" groupns=(50 50) power=.; run;
proc power; twosamplewilcoxon vardist("a")=normal(0,-1) vardist("b")=normal(0.5,1) variables="a"|"b" ntotal=100 power=.; run;
