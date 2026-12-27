/* GAP-gapsexitingone §5b re-verdict — DBENCODING= is a documented PROC
   EXPORT sub-statement (printed p. 851) opensas does not implement — an
   opensas gap, exit 2; so is a DELIMITER= of more than one character (SAS
   writes the whole string between the names and its first character between
   the values). A one-character DELIMITER=, the former subject of this
   fixture, is implemented: export_tab_dlm.sas. Typo twin:
   rc_export_stmt_typo.sas. expect-rc: 2 */
data h;
  input x;
  datalines;
1
;
run;
proc export data=h outfile="/tmp/rc_export_sgap.csv" dbms=csv;
  delimiter='ab';
run;
