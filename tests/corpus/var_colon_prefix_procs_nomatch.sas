/* GAP-meansmisc: in PROC MEANS a name prefix list that matches no
   variable is a WARNING (SAS 9.4 run: "No variables found beginning with
   'ZZ' in data set WORK.T.") and drops out of the VAR list; the emptied
   list analyzes the default variables. Invented data. Expected output:
   SAS 9.4 listing of this program.
   expect-rc: 1 */
data t;
  x1 = 1; y = 2;
run;
proc means data=t;
  var zz:;
run;
