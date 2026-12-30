/* BUG-rankmissingvar (GH#134) — RANKS names fewer variables than VAR.
   SAS 9.4 run: "ERROR: Number of VAR statement variables was not equal to
   the number of RANKS statement variables." and no OUT= (same with more
   RANKS names than VAR); opensas ranked x only and left y out at exit 0.
   expect-rc: 1 */
data a; do i=1 to 5; x=6-i; y=i*2; c="k"; output; end; run;
proc rank data=a out=r; var x y; ranks rx; run;
proc print data=r; run;
