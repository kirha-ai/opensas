/* STAT-CONTENTS-001: ODS TRACE ON with ODS SELECT POSITION logs the table's
 * SAS 9.4M9 identity (Name Position, Label Varnum, Template
 * Base.Contents.Position, Path Contents.DataSet.Position, as in the SAS logs of
 * the documented SASHELP steps) and lists only that table. Invented data. */
options nocenter linesize=160 pagesize=max;
data d; a=1; b='x'; run;
ods trace on;
proc contents varnum data=d;
ods select position;
run;
ods trace off;
