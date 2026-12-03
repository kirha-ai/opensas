/* A compute block attached to a break assigns a character report variable on
   its summary line: the Procedures Guide idiom `compute after; sector='Total:';
   endcomp;` (PROC REPORT, Using Compound Names, p.2106, output p.2107 shows
   Total: in the Sector cell of the report summary). The value is truncated to
   the variable's length (grp is $8) and `compute after grp` fills the Label
   cell of each break line. A SAS 9.4 run of this program prints the same cells:
   G1 Sub 15, G2 Sub 25, TOTAL-lo 40. */
data scores;
  length grp $8 label $12;
  grp = 'G1'; label = 'Alpha'; pts = 10; output;
  grp = 'G1'; label = 'Gamma'; pts = 5;  output;
  grp = 'G2'; label = 'Beta';  pts = 25; output;
run;

proc report data=scores nowd;
  column grp label pts;
  define grp / order 'Group';
  define label / display 'Label';
  define pts / analysis sum 'Points';
  break after grp / summarize;
  rbreak after / summarize;
  compute after;
    grp = 'TOTAL-long-text';
  endcomp;
  compute after grp;
    label = 'Sub';
  endcomp;
run;
