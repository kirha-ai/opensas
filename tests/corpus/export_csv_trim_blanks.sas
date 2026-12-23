/* GH#112: PROC EXPORT dbms=csv writes a char value WITHOUT its leading and
   trailing blanks, as SAS 9.4 does (EFI writes each value with list PUT).
   `r = substr(r, 5)` leaves blanks after the text; the export must write `two`,
   not a blank-padded quoted field. Leading blanks ('  ab') and blanks on both
   sides (' a b ') go too; the blank INSIDE 'a b' stays. Read the RAW exported
   file back (a round-trip PROC IMPORT would hide a write bug) and bracket each
   line so a stray blank or quote is visible. Verified against SAS 9.4: row 2 is
   exactly  two,two,two,ab,a b,1 . (invented data) */
data a;
  length r p q $30 lead both $10;
  r = 'one two';
  r = substr(r, 5);
  p = r;
  q = 'two';
  lead = '  ab';
  both = ' a b ';
  same = (r = q);
run;
proc export data=a outfile="tests/corpus/includes/ectb_fixture.csv" dbms=csv replace; run;
data check;
  infile "tests/corpus/includes/ectb_fixture.csv" truncover;
  length line $80;
  input line $char80.;
  line = cats('[', line, ']');
run;
proc print data=check noobs; run;
