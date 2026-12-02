/* ODS OUTPUT OneWayChiSq= / OneWayLRChiSq= with EXACT LRCHI and with a
   non-default PFORMAT=: the likelihood ratio table gains XP_LRCHI, XPT_LRCH
   (POINT) and XMP_LRCHI (MIDP); the exact rows show their value in the
   PFORMAT= format in its full width, and cValue1 is as long as that format
   (six characters at least); Name1 is as long as the longest row name. With
   MC only the label of the asymptotic row changes. Rows, values and column
   attributes are real SAS 9.4 M9 output. Invented counts. */
options nodate nonumber linesize=200;
ods graphics off;
data one; input x y n @@; datalines;
1 1 4 2 1 3 3 2 2 1 2 1 2 2 5
;
%macro show(ds, tag);
title "&tag"; proc print data=&ds; run;
proc contents data=&ds out=_c(keep=varnum name type length) noprint; run;
proc sort data=_c; by varnum; run;
data _null_; file print; set _c; put "C|&tag|" varnum '|' name '|' type '|' length '|'; run;
%mend;
ods output OneWayChiSq=c1 OneWayLRChiSq=l1; proc freq data=one; weight n; tables x / chisq(lrchi); exact lrchi; run;
%show(c1, c1) %show(l1, l1)
ods output OneWayChiSq=c2 OneWayLRChiSq=l2; proc freq data=one; weight n; tables x / chisq(lrchi); exact lrchi pchi / point midp; run;
%show(c2, c2) %show(l2, l2)
ods output OneWayChiSq=c3; proc freq data=one; weight n; tables x / chisq; exact pchi / pformat=8.6; run;
%show(c3, c3)
ods output OneWayChiSq=c4 OneWayLRChiSq=l4; proc freq data=one; weight n; tables x / chisq(lrchi); exact pchi lrchi / point pformat=10.8; run;
%show(c4, c4) %show(l4, l4)
ods output OneWayChiSq=c5; proc freq data=one; weight n; tables x / chisq; exact pchi / pformat=pvalue8.5; run;
%show(c5, c5)
ods output OneWayChiSq=c6 OneWayLRChiSq=l6; proc freq data=one; weight n; tables x / chisq(lrchi); exact lrchi / mc seed=1 n=1000; run;
%show(c6, c6) %show(l6, l6)
ods output OneWayChiSq=c7; proc freq data=one; weight n; tables x / chisq; exact pchi / midp pformat=e10.3; run;
%show(c7, c7)
ods output OneWayLRChiSq=l8; proc freq data=one; weight n; tables x y / chisq(lrchi); exact chisq; run;
%show(l8, l8)
ods output OneWayChiSq=c9; proc freq data=one; weight n; tables x / chisq; exact pchi / pformat=6.2 point; run;
%show(c9, c9)
