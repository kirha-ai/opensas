/* FEAT-filenamezip (GH#139): the FILENAME statement for an archive that does
   not exist is accepted; the first use fails. Real SAS 9.4M9 (sasrun
   2026-12-31), `infile zx(a.csv);`: "ERROR: Open failure for
   <path>/nosuch.zip during attempt to create a local file handle."
   expect-rc: 1 */
filename zx zip "tests/corpus/includes/no_such_archive.zip";
data _null_; file print; put "the FILENAME statement itself is fine"; run;
data _null_; infile zx(a.csv); input; put "not reached"; run;
