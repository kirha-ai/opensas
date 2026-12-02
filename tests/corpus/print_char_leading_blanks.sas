/* BUG-leadingblanks (PROC PRINT half): the leading blanks that every nonblank
   value of a character column shares are not printed; blanks that are not
   shared stay. SAS 9.4 (2026-12-02): y = '       2', '      10', ' ',
   '  abc' lists with two blanks removed from each value (the 2 five columns
   right of where abc starts); per BY group the count is taken again (g=1:
   ` 2` and `10`; g=2: `abc`); a single '       2' lists as `2`; under
   `format y $char10.` every blank is kept; '   lead' beside 'x' keeps its
   three blanks.
   The column spacing below is opensas's own listing layout. */
data b; length y $10; y='       2'; output; run;
proc print data=b; run;
data b2; length y $10; y='       2'; g=1; output; y='      10'; g=1; output; y=' '; g=2; output; y='  abc'; g=2; output; run;
proc print data=b2; var y; run;
proc print data=b2 noobs; var y; format y $char10.; run;
proc print data=b2; var y; by g; run;
data a; length c $10; c='   lead'; n=1; output; c='x'; n=2; output; run;
proc print data=a; run;
