/* GAP-gapsexitingone §5b re-verdict — OUTTABLE= is a documented SAS 9.4 PROC
   EXPORT option (syntax block, Procedures Guide 7th ed. printed
   pp. 851-852) opensas does not implement — an opensas gap, exit 2. (LABEL,
   the former subject of this fixture, is implemented: export_tab_dlm.sas.)
   Typo twin: rc_export_option_typo.sas. expect-rc: 2 */
data h;
  input x;
  datalines;
1
;
run;
proc export data=h outtable="t" dbms=csv;
run;
