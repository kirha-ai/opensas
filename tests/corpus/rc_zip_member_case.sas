/* FEAT-filenamezip (GH#139): ZIP member names are case-sensitive and are not
   normalized. Real SAS 9.4M9 (sasrun 2026-12-31), the archive holds a.csv:
   `infile z(A.CSV);` → "ERROR: Entry A.CSV in zip file <path> does not
   exist." and "ERROR: Physical file does not exist, A.CSV."
   expect-rc: 1 */
filename z zip "tests/corpus/includes/zip_main.zip";
data _null_; infile z(A.CSV); input; put "not reached"; run;
