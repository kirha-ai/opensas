/* expect-rc: 2
 * STAT-DATASET-004: a TYPE=DISTANCE member is a MODECLUS input type (S154
 * p.10889: the whole matrix is used, symmetry not required). SAS 9.4 runs it;
 * opensas distance input to MODECLUS is a loud gap (STAT-MODECLUS-001), never
 * a coordinate read of the distance rows. Invented data.
 */
data d2(type=distance);
  length city $8;
  input city $ a b c;
  datalines;
A 0 . .
B 3 0 .
C 4 5 0
;
proc modeclus data=d2 method=1 r=4; id city; run;
