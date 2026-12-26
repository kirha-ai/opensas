/* expect-rc: 0
 * PROC VARCLUS: after a split the variables on the first rotated component keep the old
 * cluster number, also when the other part explains more variance. Here cluster 1
 * {a,b,e,f} splits into {a,b} (variation explained 1.926388), which stays cluster 1, and
 * {e,f} (1.952619), the new cluster 3. Invented data. Expected rows: SAS 9.4 /
 * SAS/STAT 15.4 listing of this exact program.
 */
title;
options nodate nonumber nocenter linesize=160 pagesize=max;
data vc;
  do i = 1 to 30;
    a = mod(i*7, 11) + i/5; b = a + mod(i*3, 5); c = mod(i*5, 13) - i/7; d = c*2 + mod(i, 4);
    e = mod(i*11, 17); f = e - a/3 + mod(i,3);
    output;
  end;
run;
proc varclus data=vc maxclusters=3; var a b c d e f; run;
