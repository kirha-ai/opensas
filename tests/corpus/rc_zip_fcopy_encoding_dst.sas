/* FEAT-filenamezip x FEAT-encodingopt: a TARGET fileref declared with a
   converting ENCODING= (wlatin1) is refused by FCOPY too — the records would
   be written unconverted. A ZIP member to an encoding="utf-8" target copies.
   expect-rc: 2 */
filename src zip "tests/corpus/includes/zip_main.zip" member="a.csv";
filename ok temp encoding="utf-8";
data _null_; file print; rc = fcopy("src", "ok"); put rc=; run;
data _null_; file print; infile ok; input; put _infile_; run;
filename w temp encoding="wlatin1";
data _null_; rc = fcopy("src", "w"); put "not reached " rc=; run;
