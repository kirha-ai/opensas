/* FEAT-filenamezip (GH#139): a file that is not a ZIP archive. Real SAS
   9.4M9 (sasrun 2026-12-31), `infile zn(a.csv);`: ERROR: The file "<path>"
   exists and is not a zip file.  The output file must be a zip file.
   expect-rc: 1 */
filename zn zip "tests/corpus/includes/zip_notzip.zip";
data _null_; infile zn(a.csv); input; put "not reached"; run;
