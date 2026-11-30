/* GAP-gapsexitingone §5b re-verdict — FORCE is a documented SAS 9.4 PROC
   DATASETS statement option (Summary of Optional Arguments, Procedures
   Guide 7th ed. printed pp. 578-579) opensas does not implement — an
   opensas gap, exit 2. Typo twin: rc_datasets_option_typo.sas.
   (This fixture pinned NOPRINT until GH#66 implemented it — SAS accepts
   NOPRINT with status 0; see datasets_noprint.sas.)
   expect-rc: 2 */
data h;
  input x;
  datalines;
1
;
run;
proc datasets library=work force nolist;
run;
quit;
