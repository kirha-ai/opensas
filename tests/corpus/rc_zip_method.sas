/* FEAT-filenamezip (GH#139): a member compressed with a method other than
   stored (0) and deflate (8) — here bzip2 (12) — is refused by name. The
   member LIST of such an archive is still exact (real SAS 9.4M9: DNUM 1), so
   DOPEN works and the read is what stops. Real SAS refuses the read as well
   ("ERROR: Open failure for <path> during attempt to create a local file
   handle.").
   expect-rc: 2 */
filename g zip "tests/corpus/includes/zip_bzip2.zip";
data _null_; file print; f = dopen("g"); n = dnum(f); m = dread(f, 1); put f= n= m=; rc = dclose(f); run;
data _null_; infile g(a.csv); input; put _infile_; run;
