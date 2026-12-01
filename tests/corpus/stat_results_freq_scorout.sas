/* SCOROUT: the row and column scores are listed between the table and its
   statistics, with chi-square, measures or CMH statistics (a request for CMH
   alone listed no scores; without statistics there are none), per stratum
   for a multiway request, and first under TABLES NOPRINT. They are the ODS
   objects RowScores and ColScores; their "Scores for Table" heading belongs
   to neither and is dropped by a SELECT list. Placement, headings and the
   blocks kept under ODS SELECT/EXCLUDE follow real SAS 9.4 M9 on these
   steps (ODS TRACE order CrossTabFreqs, RowScores, ColScores, ChiSq/CMH).
   Invented counts. */
options nodate nonumber;
ods graphics off;
data t; input a b s n @@; datalines;
1 1 1 5 1 2 1 3 2 1 1 2 2 2 1 6 1 1 2 4 1 2 2 4 2 1 2 3 2 2 2 5
;
data u; input a b n @@; datalines;
1 1 5 1 2 3 1 3 2 2 1 2 2 2 6 2 3 4 3 1 1 3 2 3 3 3 7
;
data st3; input s a b n @@; datalines;
1 1 1 10 1 1 2 4 1 1 3 2 1 2 1 3 1 2 2 9 1 2 3 5 1 3 1 1 1 3 2 6 1 3 3 11
2 1 1 8 2 1 2 5 2 1 3 3 2 2 1 4 2 2 2 7 2 2 3 6 2 3 1 2 2 3 2 5 2 3 3 9
;
title 'cmh scorout'; proc freq data=u; weight n; tables a*b / cmh scorout; run;
title 'chisq scorout noprint'; proc freq data=u; weight n; tables a*b / chisq scorout noprint; run;
title 'strata cmh scorout noprint'; proc freq data=st3; weight n; tables s*a*b / cmh scorout noprint; run;
title 'scorout alone'; proc freq data=u; weight n; tables a*b / scorout; run;
title 'select RowScores'; ods select RowScores; proc freq data=u; weight n; tables a*b / chisq scorout; run;
title 'exclude ChiSq'; ods exclude ChiSq; proc freq data=u; weight n; tables a*b / chisq scorout; run;
title 'select ColScores CMH'; ods select ColScores CMH; proc freq data=st3; weight n; tables s*a*b / cmh scorout; run;
