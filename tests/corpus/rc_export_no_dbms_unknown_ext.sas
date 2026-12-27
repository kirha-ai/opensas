/* BUG-emptyoutput: PROC EXPORT without DBMS= takes the type from the OUTFILE
   extension; an unknown or missing extension is the USER's error (SAS 9.4 run:
   "Unable to determine datasource type.  Please use the DBMS= option."). It
   used to write CSV into any file name. expect-rc: 1 */
data h; x=1; run;
proc export data=h outfile="/tmp/rc_export_nodbms.dat"; run;
