/* FEAT-filenamezip (GH#139): FCOPY INTO a ZIP member (real SAS 9.4M9: rc=0,
   the member is written) is a named gap — there is no ZIP writer.
   expect-rc: 2 */
filename src zip "tests/corpus/includes/zip_main.zip" member="a.csv";
filename dz zip "tests/corpus/includes/zip_never_written.zip" member="copy.csv";
data _null_; rc = fcopy("src", "dz"); put rc=; run;
