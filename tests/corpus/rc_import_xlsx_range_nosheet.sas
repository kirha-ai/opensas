/* FEAT-importrange (GH#144): a RANGE= whose sheet the workbook does not have
   is the USER's error — exit 1, not an opensas gap (D-009). SAS 9.4 M9:
     Couldn't find sheet in spreadsheet
     Requested Input File Is Invalid
     ERROR: Import unsuccessful.  See SAS Log for details.
   and no data set. The same run for the absolute form "Table 1$$A$4:$D$7":
   the sheet name ends at the LAST `$`, so that is a sheet "Table 1$$A$4:$D"
   nobody has. (The reader's "requested SHEET= not found" was an UNSUPPORTED,
   exit 2, before this ticket — one condition, one rc.)
   expect-rc: 1 */
proc import datafile="tests/corpus/includes/import_range.xlsx" out=r dbms=xlsx replace;
    range="Nope$A1:0";
    getnames=yes;
run;
proc print data=r; run;
