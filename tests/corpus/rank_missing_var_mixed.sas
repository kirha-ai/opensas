/* BUG-rankmissingvar (GH#134) — one good VAR variable and one unknown.
   SAS 9.4 run: only "ERROR: Variable NOSUCHVAR not found." (the RANKS count
   is not checked once a name failed); opensas panicked. expect-rc: 1 */
data a; do i=1 to 5; x=6-i; y=i*2; c="k"; output; end; run;
proc rank data=a out=r; var x NoSuchVar; ranks rx; run;
proc print data=r; run;
