/* BUG-datefnshift / D-036: with no OPTIONS LINESIZE= PUT to the log and
   FILE PRINT wraps at 132 columns (the batch default); an item longer than a
   line is cut into 132-byte pieces. Invented data. */
data _null_;
  length s $300;
  s=substr(repeat('abcdefghij',29),1,290);
  put s;
  put 'short line';
  file print;
  put s;
  put 'print short';
run;
