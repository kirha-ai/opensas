/* FEAT-filenamezip (GH#139): an encrypted member (general-purpose flag bit
   0) is refused by name, never read as if its bytes were the data. Real SAS
   9.4M9 (sasrun 2026-12-31) refuses it too ("ERROR: Open failure for <path>
   during attempt to create a local file handle."); SAS has ways to supply a
   password that opensas lacks, so this is a gap.
   expect-rc: 2 */
filename g zip "tests/corpus/includes/zip_encrypted.zip";
data _null_; infile g(a.csv); input; put _infile_; run;
