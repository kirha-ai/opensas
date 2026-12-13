/* BUG-infileput: `put _infile_;` — _INFILE_ referenced ONLY in a PUT
   statement (named output `put _infile_=;` is an error in SAS 9.4, pinned by
   rc_put_infile_named). Was: uninitScanStmt's .put case dropped .variable/.named
   items, so refs_infile was never set, the raw record was never published, and
   PUT rendered `.`. Must print the raw current input record. */
data _null_;
  input x $;
  put _infile_;
datalines;
hello raw
second line
;
run;
