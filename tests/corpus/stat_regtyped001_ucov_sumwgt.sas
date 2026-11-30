/* STAT-REGTYPED-001 shape (4): SUMWGT in a hand-made TYPE=UCOV set.
 * Verified token for token against a batched SAS 9.4 run (invented data;
 * the set holds the weighted moments of a 12-row weighted sample, sum of
 * weights 13, stored to 7 significant digits): with MEAN (U1, two models),
 * without MEAN (U2: means 0), SUMWGT equal to N (U4). SAS rule: crossproducts
 * N*UCOV, sums W*mean, intercept total W, DF from N. A SUMWGT that makes the
 * corrected matrix indefinite (SAS run U3, W=24: SAS reports every regressor
 * aliased) stays a loud gap.
 */
options nodate nonumber nocenter linesize=120 pagesize=max;
ods graphics off;
%macro mk(name, mean, sumwgt);
data &name(type=ucov); length _type_ $8 _name_ $8; input _type_ $ _name_ $ x1 x2 y;
if _type_='MEAN' and not &mean then delete;
if _type_='SUMWGT' then do; x1=&sumwgt; x2=&sumwgt; y=&sumwgt; end;
datalines;
MEAN . 6.230769 6.538462 12.72538
N . 12 12 12
SUMWGT . 13 13 13
UCOV x1 51.07692 51.51538 104.3638
UCOV x2 51.51538 54.10769 105.1585
UCOV y 104.3638 105.1585 213.7578
;
run;
%mend;
/* U1 */
%mk(u1, 1, 13);
proc reg data=u1; model y = x1 x2; run; quit;
/* U2 without MEAN */
%mk(u2, 0, 13);
proc reg data=u2; model y = x1 x2; run; quit;
/* U4 SUMWGT = N */
%mk(u4, 1, 12);
proc reg data=u4; model y = x1 x2; run; quit;
/* U5 one regressor */
proc reg data=u1; model y = x1; run; quit;
