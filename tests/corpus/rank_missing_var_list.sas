/* BUG-rankmissingvar (GH#134) — every bad name of the VAR statement is
   reported, a character variable included. SAS 9.4 run: "Variable NOSUCHVAR
   not found." / "Variable c in list does not match type prescribed for this
   list." / "Variable NOSUCH2 not found."; opensas wrote the input back
   unranked at exit 0. expect-rc: 1 */
data a; do i=1 to 5; x=6-i; y=i*2; c="k"; output; end; run;
proc rank data=a out=r; var nosuchvar c nosuch2; run;
proc print data=r; run;
