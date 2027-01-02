/* FEAT-filenamezip x FEAT-encodingopt: FCOPY copies records without
   converting them. With no ENCODING=, or encoding="utf-8", on both filerefs
   it copies (rc=0). A SOURCE fileref declared with a converting ENCODING=
   (wlatin1) is a named gap: what real SAS writes there was not run.
   expect-rc: 2 */
filename plain "tests/corpus/includes/bom_kept_plain.csv";
filename u8 "tests/corpus/includes/bom_kept_plain.csv" encoding="utf-8";
filename o1 temp;
filename o2 temp encoding="utf-8";
data _null_; file print; rc1 = fcopy("plain", "o1"); rc2 = fcopy("u8", "o2"); put rc1= rc2=; run;
data _null_; file print; infile o2 end=e; input; if e then put "records copied: " _n_; run;
filename w "tests/corpus/includes/bom_kept_plain.csv" encoding="wlatin1";
data _null_; rc = fcopy("w", "o1"); put "not reached " rc=; run;
