/* ODS OUTPUT OneWayChiSq= with EXACT PCHI or CHISQ: the Pearson table gains
   the exact p-value row (XP_PCHI), the point probability under POINT
   (XPT_PCHI) and the mid p-value under MIDP (XMP_PCHI), and the asymptotic
   row is relabelled; with MC the estimates go to another table and only the
   label changes. The likelihood ratio table keeps its three rows. Rows and
   values are real SAS 9.4 M9 output. Invented counts. */
options nodate nonumber linesize=200;
ods graphics off;
data one; input x y n @@; datalines;
1 1 4 2 1 3 3 2 2 1 2 1 2 2 5
;
ods output OneWayChiSq=c1; proc freq data=one; weight n; tables x y / chisq; exact pchi; run;
title 'c1'; proc print data=c1; run;
ods output OneWayChiSq=c2 OneWayLRChiSq=l2; proc freq data=one; weight n; tables x / chisq(lrchi); tables y / chisq; exact chisq / point; run;
title 'c2'; proc print data=c2; run; title 'l2'; proc print data=l2; run;
ods output OneWayChiSq=c3; proc freq data=one; weight n; tables x / chisq; exact pchi / midp; run;
title 'c3'; proc print data=c3; run;
ods output OneWayChiSq=c4; proc freq data=one; weight n; tables x / chisq testp=(40 40 20); tables y / chisq; exact pchi / mc seed=1 n=1000; run;
title 'c4'; proc print data=c4; run;
ods output OneWayChiSq=c5; proc freq data=one; weight n; tables x / chisq; tables y / chisq; run;
title 'c5'; proc print data=c5; run;
