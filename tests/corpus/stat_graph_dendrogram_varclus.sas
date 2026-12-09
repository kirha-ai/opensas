/* expect-rc: 0
 * Default dendrogram of PROC VARCLUS under ODS GRAPHICS ON, invented data in
 * which the split search moves a variable into a cluster of another branch.
 * The dendrogram preserves the split history: leaves, lowest first, v2 v6 v3 v1
 * v4 v5, joined at the proportions of variance explained of the Cluster
 * Quality table (0.9616, 0.9044, 0.8248, 0.7305, 0.5141). PLOTS=NONE and
 * NOPRINT draw nothing. */
options nodate nonumber nocenter linesize=160 pagesize=max;
title;
ods graphics on;
data r; input v1 v2 v3 v4 v5 v6; datalines;
-0.3 -0.5 -0.5 1.5 1.0 -0.1
0.4 -0.7 -1.4 -0.5 -0.1 1.1
-0.7 -0.7 -1.9 0.3 0.6 2.1
-0.1 -0.1 -0.1 1.1 0.5 -0.1
-1.7 -0.7 -1.4 -0.2 0.8 2.3
-0.3 0.1 -0.6 0.3 0.8 0.4
-1.2 -1.4 -0.9 1.0 0.5 1.8
-0.4 0.5 1.0 -0.7 -2.1 -0.0
0.1 0.3 0.4 0.2 -0.1 0.5
0.3 0.6 0.1 -0.1 0.7 -1.4
-0.5 -0.5 -0.5 0.3 -0.4 2.0
0.2 0.1 -1.1 -0.2 0.7 -0.7
;
proc varclus data=r maxclusters=6; var v1-v6; run;
proc varclus data=r plots=none; var v1-v6; run;
proc varclus data=r noprint outstat=o; var v1-v6; run;
