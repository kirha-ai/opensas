/* BUG-bomkept (GH#146): a UTF-8 byte order mark (EF BB BF) at the start of an
   external text file is not data. Every expected value below is what real SAS
   9.4M9 (9.04.01M9P060525, Linux x64, UTF-8 session) printed for files with
   the same bytes (probe run 2026-12-31):
     - INFILE, DSD list input: record 1 `6B202020`, record 2 `61202020`,
       record 3 (a mark in mid-file is DATA) `EFBBBF7A`.
     - column input / LENGTH= / _INFILE_: record 1 is `k,n`, length 3.
     - LRECL=4 counts after the mark is dropped: `abcd`, length 4.
     - FIRSTOBS=2 skips the record that carried the mark: `612C31`, `EFBBBF`.
     - a file holding only the mark: 1 record, length 0.
     - PROC IMPORT CSV / TAB / DLM, GETNAMES=YES: variables `k n`.
     - PROC IMPORT CSV GETNAMES=NO DATAROW=1: VAR1 is `6B202020` in row 1.
     - %INCLUDE by fileref and by path runs the file.
   The file without a mark reads the same as before. */
filename b "tests/corpus/includes/bom_kept.csv";
filename s "tests/corpus/includes/bom_kept_short.txt";
filename o "tests/corpus/includes/bom_kept_only.txt";
filename i "tests/corpus/includes/bom_kept_inc.sas";

title 'A: INFILE by fileref, DSD list input';
data _null_; file print; infile b dsd; length s $8; input s $ t $;
  h=put(s,$hex8.); put _n_= h=; run;

title 'B: INFILE by path, column input, LENGTH=, _INFILE_';
data _null_; file print; infile "tests/corpus/includes/bom_kept.csv" length=l;
  input @1 c $char3.; h=put(c,$hex6.); il=lengthn(_infile_); put _n_= h= l= il=; run;

title 'C: LRECL=4 counts after the mark';
data _null_; file print; infile s lrecl=4; input;
  il=lengthn(_infile_); h=put(_infile_,$hex8.); put _n_= il= h=; run;

title 'D: FIRSTOBS=2';
data _null_; file print; infile b firstobs=2; input @1 c $char3.;
  h=put(c,$hex6.); put _n_= h=; run;

title 'E: a file holding only the mark is one empty record';
data _null_; file print; infile o; input; il=lengthn(_infile_); put _n_= il=; run;

title 'F: no mark, unchanged';
data _null_; file print; infile "tests/corpus/includes/bom_kept_plain.csv" dsd;
  length s $8; input s $ t $; h=put(s,$hex8.); put _n_= h=; run;

title 'G: PROC IMPORT CSV';
proc import datafile="tests/corpus/includes/bom_kept.csv" out=i1 dbms=csv replace; getnames=yes; run;
proc contents data=i1 short; run;
data _null_; file print; set i1; h=put(k,$hex8.); put _n_= h= n=; run;

title 'H: PROC IMPORT CSV GETNAMES=NO DATAROW=1';
proc import datafile="tests/corpus/includes/bom_kept.csv" out=i2 dbms=csv replace; getnames=no; datarow=1; run;
data _null_; file print; set i2; h=put(var1,$hex8.); put _n_= h= var2=; run;

title 'I: PROC IMPORT TAB';
proc import datafile="tests/corpus/includes/bom_kept.tab" out=i3 dbms=tab replace; getnames=yes; run;
proc contents data=i3 short; run;

title 'J: PROC IMPORT DLM';
proc import datafile="tests/corpus/includes/bom_kept.psv" out=i4 dbms=dlm replace; delimiter='|'; getnames=yes; run;
proc contents data=i4 short; run;

title 'K: PROC IMPORT CSV, no mark, unchanged';
proc import datafile="tests/corpus/includes/bom_kept_plain.csv" out=i5 dbms=csv replace; getnames=yes; run;
proc contents data=i5 short; run;

title 'L: %INCLUDE by fileref and by path';
%include i;
%include "tests/corpus/includes/bom_kept_inc.sas";
