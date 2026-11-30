/* expect-rc: 2
 * STAT-REGTYPED-001: a TYPE=UCOV set whose SUMWGT (24, twice N) makes the
 * corrected matrix N*UCOV - W*mean*mean' indefinite. SAS 9.4 (batched run
 * U3) then reports every regressor as a multiple of the intercept (Model DF
 * 0, Intercept B); that aliasing rule is not reproduced, so it is a loud gap.
 * Invented data.
 */
ods graphics off;
data u3(type=ucov); length _type_ $8 _name_ $8; input _type_ $ _name_ $ x1 x2 y;
datalines;
MEAN . 6.230769 6.538462 12.72538
N . 12 12 12
SUMWGT . 24 24 24
UCOV x1 51.07692 51.51538 104.3638
UCOV x2 51.51538 54.10769 105.1585
UCOV y 104.3638 105.1585 213.7578
;
run;
proc reg data=u3; model y = x1 x2; run; quit;
