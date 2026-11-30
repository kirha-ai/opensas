/* expect-rc: 2
 * STAT-DATASET-002: TYPE=CALISFIT (S154 Appendix A printed p.10871) is written only by PROC
 * CALIS OUTFIT= (fit-index names and values, printed pp.1668-1669), which is not
 * implemented (STAT-CALIS-028). The option must fail visibly (D-009 gap),
 * never be ignored. Invented data.
 */
data a; input x y @@; datalines;
1 2 2 3 3 5 4 4 5 7 6 6
;
proc calis data=a outfit=fit; path y <- x; run;
