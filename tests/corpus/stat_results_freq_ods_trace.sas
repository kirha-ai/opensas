/* ODS TRACE for PROC FREQ: object names, labels, templates and paths of the
   routed tables, in the order SAS 9.4 M9 reports them for the same twelve steps
   (96 records; the risk tables follow MEASURES and precede the relative
   risks). Paths are Freq.TableN for a request, Freq.TableMofN for
   stratum M of multiway request N with the across-strata objects back under
   Freq.TableN, and Freq.ByGroupG.* under BY. ODS GRAPHICS is off, so the
   statistical graphs (DeviationPlot, AgreePlot) add no records. Invented
   counts. */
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
ods trace on;
title 'V1'; proc freq data=t nlevels; weight n; tables a b a*b / chisq; run;
title 'V2'; proc freq data=t; weight n; tables s*a*b / cmh agree measures; run;
title 'V3'; proc freq data=u; weight n; tables a*b / chisq measures agree trend jt plcorr cl; tables a / chisq; run;
title 'V4'; proc freq data=t; weight n; by s; tables a*b / list; tables a*b / crosslist chisq; run;
title 'V5'; proc freq data=u; weight n; tables a*b / all; tables b*a / measures noprint; run;
title 'V6'; proc freq data=t; weight n; tables a*b / trend jt noprint; tables a / chisq(lrchi); run;
title 'V7'; proc freq data=st3; weight n; tables s*a*b / agree cmh noprint; run;
title 'V8'; proc freq data=t nlevels; weight n; by s; tables a; run;
title 'V9'; proc freq data=t; weight n; tables a*b / list; tables s*a*b / list; tables a*b / crosslist; run;
title 'W1'; proc freq data=t; weight n; tables s*a*b / cmh agree measures relrisk riskdiff; run;
title 'W2'; proc freq data=t; weight n; tables a*b / riskdiff; tables a*b / relrisk; tables a*b / riskdiff(column=2) chisq; run;
title 'W3'; proc freq data=t; weight n; tables a*b / relrisk measures noprint; run;
ods trace off;
