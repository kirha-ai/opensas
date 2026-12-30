/* BUG-rankmissingvar (GH#134) — an unknown BY variable. SAS 9.4 run: only
   "ERROR: Variable NOSUCHBY not found." (the BY statement fails first, the
   unknown VAR name after it is not reported); opensas ignored the BY and
   ranked the whole table as one group at exit 0. expect-rc: 1 */
data a; do i=1 to 5; x=6-i; y=i*2; c="k"; output; end; run;
proc rank data=a out=r; by nosuchby; var nosuchvar; ranks rx; run;
proc print data=r; run;
