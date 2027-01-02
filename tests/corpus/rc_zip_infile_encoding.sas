/* FEAT-filenamezip x FEAT-encodingopt: ENCODING= on an INFILE that reads a
   ZIP member. encoding="utf-8" changes nothing and the member reads as usual.
   A converting encoding (wlatin1) was not run against a ZIP member on real
   SAS, and a member's byte order mark rule differs from a DISK file's, so it
   is a named gap rather than an unconverted read.
   expect-rc: 2 */
filename z zip "tests/corpus/includes/zip_main.zip";
data _null_; file print; infile z(a.csv) encoding="utf-8"; input; put _infile_; run;
data _null_; infile z(a.csv) encoding="wlatin1"; input; put "not reached"; run;
