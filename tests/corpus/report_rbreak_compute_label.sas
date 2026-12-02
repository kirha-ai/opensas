/* A report-item compute block on a DISPLAY character column labels the RBREAK
   SUMMARIZE line. Procedures Guide, PROC REPORT: a block attached to a report
   item can "change the value for a report item, such as showing the word Total
   on a summary line" (Using Compute Blocks, p.2100); the item may be a data set
   variable (COMPUTE statement, p.2151); _BREAK_ is blank on a detail row and
   _RBREAK_ on a break at the end of the report (p.2106). The detail rows keep
   their data set value; the summary line (statistics only, pp.2175-2176) gets
   TOTAL in the Label cell next to the sum. */
data scores;
  length grp $8 label $12;
  grp = 'G1'; label = 'Alpha'; pts = 10; output;
  grp = 'G2'; label = 'Beta';  pts = 25; output;
run;

proc report data=scores nowd;
  column grp label pts;
  define grp / order 'Group';
  define label / display 'Label';
  define pts / analysis sum 'Points';
  rbreak after / summarize;
  compute label;
    if _break_ = '_RBREAK_' then label = 'TOTAL';
  endcomp;
run;
