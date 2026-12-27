/* GAP-missingrest: OPTIONS MISSING='X' in the UNIVARIATE, CORR and MEANS
   listings. Real SAS 9.4 M9 (SAS Studio) prints X, in place of the period,
   for: UNIVARIATE Std Deviation, Variance, Skewness, Kurtosis, Coeff
   Variation, Std Error Mean, Student's t and its p-value (one observation)
   and the missing value of the Missing Values table; CORR Std Dev of the
   Simple Statistics and the r and p cells without enough observations;
   MEANS Std Dev, t Value, Pr > |t|, Std Error and Coeff of Variation.
   (The layout of the UNIVARIATE and CORR tables is opensas's own.) */
options missing='X' ls=100 nocenter;
data d; input g $ x y; datalines;
a 4 .
a . 2
b 7 3
;
title 'U1'; proc univariate data=d; var x; where g='a'; run;
title 'C1'; proc corr data=d; var x y; where g='a'; run;
title 'C2'; proc corr data=d; var x y; run;
title 'M1'; proc means data=d n mean std t probt stderr cv; var x y; where g='a'; run;
title 'M2'; proc means data=d n mean t probt maxdec=2; var x y; where g='a'; run;
