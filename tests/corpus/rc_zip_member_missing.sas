/* FEAT-filenamezip (GH#139): INFILE on a member the archive does not hold.
   Real SAS 9.4M9 (sasrun 2026-12-31), `infile z(nosuch.csv);`:
     ERROR: Entry nosuch.csv in zip file <path>/zip_main.zip does not exist.
     ERROR: Physical file does not exist, nosuch.csv.
   and the step stops. Member names match exactly: SAS gives the same two
   ERRORs for A.CSV, ./a.csv and meta (the entry is `meta/`). A user error.
   expect-rc: 1 */
filename z zip "tests/corpus/includes/zip_main.zip";
data _null_; infile z(nosuch.csv); input; put "not reached"; run;
