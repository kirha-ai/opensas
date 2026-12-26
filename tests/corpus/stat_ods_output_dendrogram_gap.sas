/* expect-rc: 2
 * GAP-graphodsoutput: ODS OUTPUT Dendrogram= for a PROC CLUSTER ID variable that carries a
 * format is not verified against SAS (length and text of Name), so the request fails
 * visibly after the not-created warning; the dendrogram itself is drawn. Invented data.
 */
ods graphics on;
data line(type=distance);
  length name $4;
  input name $ a b c;
  format name $4.;
  datalines;
a 0 . .
b 10 0 .
c 30 20 0
;
ods output Dendrogram=cd;
proc cluster data=line method=average noeigen; id name; run;
