/* BUG-cntloutcolumns — a CNTLIN= control dataset whose FILL column asks for
   a PICTURE fill character opensas does not implement fails loud (gap,
   exit 2) instead of building the picture without it. expect-rc: 2 */
data ctl;
  length fmtname $8 start end $16 label $10 type fill $1;
  fmtname = 'PF'; start = '0'; end = '999'; label = '009.9'; type = 'P'; fill = '*';
run;
proc format cntlin=ctl; run;
