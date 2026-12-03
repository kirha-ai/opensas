/* _BREAK_ on a BREAK <var> SUMMARIZE line holds the NAME of the break variable,
   and a compute block on an ORDER variable sees a blank on a repeated value.
   The Procedures Guide gives two readings for _BREAK_ (p.2106 "the value of the
   break variable", p.2124 "the name of the break variable"); a SAS 9.4 run of
   this shape settles it: the name, compared case-sensitively. The same run
   shows the block attached to the break running after the report-item blocks
   (label ends as AFTER on the last line), and the ORDER variable arriving blank
   in its own block on a repeat row (`grp = 'd' || grp` printed dG1 then d).
   Here the block stores a plain `d` on every detail row; the summary cells are
   the ones of that run: G1 ITEM 15, G2 ITEM 25, Total AFTER 40. */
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
  compute grp;
    if _break_ = '_RBREAK_' then grp = 'Total';
    else if _break_ = ' ' then grp = 'd';
  endcomp;
  compute label;
    if _break_ = 'grp' then label = 'ITEM';
    if _break_ = '_RBREAK_' then label = 'ITEM';
  endcomp;
  compute after;
    label = 'AFTER';
  endcomp;
run;
