/* FEAT-filenamezip (GH#139): FCOPY of a member the archive does not hold.
   Real SAS 9.4M9 (sasrun 2026-12-31): the log gets "ERROR: Entry nosuch.csv
   in zip file <path> does not exist.", FCOPY returns 20006, SYSMSG() is
   "ERROR: Physical file does not exist, nosuch.csv.", the target is not
   created, and the program goes on (the return code is there to be tested).
   expect-rc: 1 */
filename src zip "tests/corpus/includes/zip_main.zip" member="nosuch.csv";
filename dst temp;
data _null_; file print; length msg $80; rc = fcopy("src", "dst"); msg = sysmsg(); put rc= msg=; run;
data _null_; file print; put "the next step runs"; run;
