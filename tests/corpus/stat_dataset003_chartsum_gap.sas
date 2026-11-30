/* expect-rc: 2
 * STAT-DATASET-003: TYPE=CHARTSUM (S154 p. 10884) is a BOXPLOT summary data
 * set. Its typed read (and OUTHISTORY= production) belong to STAT-BOXPLOT-001/
 * -004; until then a TYPE=CHARTSUM input must fail visibly (D-009 gap), never
 * be analysed as raw rows. Invented data.
 */
data hist(type=chartsum); input g xL xM xX xH xS xN @@; datalines;
1 1 2 2 3 0.8 5 2 2 3 3 4 0.7 5
;
proc boxplot data=hist; plot x*g; run;
