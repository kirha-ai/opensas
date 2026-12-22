/* BUG-emptyoutput: PROC EXPORT without DBMS= and a .txt file is DBMS=TAB in SAS
   (tab-delimited); opensas writes CSV only, so it stops loudly instead of
   writing comma text into a .txt file. expect-rc: 2 */
data h; x=1; run;
proc export data=h outfile="/tmp/rc_export_nodbms.txt"; run;
