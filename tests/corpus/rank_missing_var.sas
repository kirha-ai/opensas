/* BUG-rankmissingvar (GH#134) — a VAR variable that is not in DATA=.
   SAS 9.4 run: "ERROR: Variable NOSUCHVAR not found.", the step stops and
   OUT= is not written; opensas panicked (rc 134). expect-rc: 1 */
data a; do i=1 to 5; x=6-i; y=i*2; c="k"; output; end; run;
proc rank data=a out=r; var nosuchvar; ranks rr; run;
proc print data=r; run;
