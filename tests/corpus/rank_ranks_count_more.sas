/* BUG-rankmissingvar (GH#134) — RANKS names more variables than VAR.
   SAS 9.4 run: "ERROR: Number of VAR statement variables was not equal to
   the number of RANKS statement variables."; opensas added an all-missing
   ry column at exit 0. expect-rc: 1 */
data a; do i=1 to 5; x=6-i; y=i*2; c="k"; output; end; run;
proc rank data=a out=r; var x; ranks rx ry; run;
proc print data=r; run;
