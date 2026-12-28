/* GAP-dictmembers (GH#121): dictionary.members / sashelp.vmember list the
   members of a library — LIBNAME, MEMNAME, MEMTYPE here (opensas has no
   per-libref ENGINE record, no index-creation support, and WORK has no
   backing directory, so ENGINE/INDEX/PATH/DBMS_MEMTYPE are not columns at
   all — selecting one fails loud as "column not found", see
   sql_dict_members_unsupported_column.sas). Deterministic: two in-memory
   WORK datasets, no SAS-internal catalog members (opensas tracks none yet)
   in the row set. Also exercises the `sashelp.vmember` alias (ISS-dictviews). */
data work.t1; x=1; run;
data work.t2; y=2; run;
proc sql noprint;
  select memname, memtype
    into :mems separated by ' ', :types separated by ' '
  from sashelp.vmember
  where libname='WORK'
  order by memname;
quit;
data _null_;
  put "mems=&mems";
  put "types=&types";
run;
