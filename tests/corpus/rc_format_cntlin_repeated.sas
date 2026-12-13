/* BUG-picturefuzz: a CNTLIN= control dataset repeating a character key is an
   error, as in SAS 9.4 ("For format $OVD, this range is repeated, or values
   overlap: a-a") — never installed with the first label winning.
   expect-rc: 1 */
data ctl;
  length fmtname $8 type $1 start end label $10;
  fmtname = '$ovd'; type = 'C';
  start = 'a'; end = 'a'; label = 'first'; output;
  start = 'a'; end = 'a'; label = 'second'; output;
  start = 'b'; end = 'b'; label = 'bee'; output;
run;
proc format cntlin=ctl; run;
