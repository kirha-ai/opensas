/* BUG-emptyoutput / GAP-emptyoutputmore: PROC EXPORT without DBMS= takes the
   type from the extension; a .xlsx file is DBMS=XLSX in SAS (a workbook).
   opensas writes delimited files only (CSV, TAB, DLM), so it stops loudly
   instead of writing delimited text into a .xlsx file. (A .txt file, the
   former subject of this fixture, is now written tab-delimited: see
   export_tab_dlm.sas.) expect-rc: 2 */
data h; x=1; run;
proc export data=h outfile="/tmp/rc_export_nodbms.xlsx"; run;
