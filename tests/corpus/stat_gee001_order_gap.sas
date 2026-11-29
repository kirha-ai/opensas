/* expect-rc: 2
 * STAT-GEE-001: a repeated NAMELEN= PROC option is not verified against SAS
 * output (only DESCENDING and ORDER= repeats were replayed); the step must
 * fail visibly (D-009 gap) without a partial listing. Invented data.
 */
options linesize=160;
data visits;
input id grp $ t y w;
datalines;
1 a 1 1 1
1 a 2 0 2
2 b 1 0 1
2 b 2 1 1
3 a 1 1 1
3 a 2 1 1
;
run;
proc gee data=visits namelen=20 namelen=32;
class id grp;
model y = grp t / dist=bin link=logit;
repeated subject=id / type=exch;
run;
