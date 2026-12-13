/* BUG-picturefuzz: a CNTLIN= control dataset with overlapping ranges is an
   error, as in SAS 9.4 ("These two ranges overlap: 1-5 and 3-8") — never
   installed with a first-match resolution. expect-rc: 1 */
data ctl;
  length fmtname $8 type $1 start end label $10;
  fmtname = 'ova'; type = 'N';
  start = '1'; end = '5'; label = 'A'; output;
  start = '3'; end = '8'; label = 'B'; output;
run;
proc format cntlin=ctl; run;
