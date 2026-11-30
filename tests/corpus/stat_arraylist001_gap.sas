/* STAT-ARRAYLIST-001 loud gap: a special name list in a step with two SET
   statements. SAS 9.4 (verified): `set two; set one; array nn{*} _numeric_;`
   gives dim 3 and `set two; array nn{*} _numeric_; set one;` gives dim 1,
   but opensas seeds the second SET's columns ahead of its statement, so the
   step stops with an ERROR and rc 2 instead of a wrong count.
   expect-rc: 2 */
data one; x1=1; x2=2; s1='p'; output; run;
data two; y1=5; s2='q'; output; run;
data _null_; put 'BEFORE GAP'; run;
data _null_; set two; array nn{*} _numeric_; set one; n=dim(nn); put 'G1 ' n=; run;
