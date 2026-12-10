/* expect-rc: 1 (the tie WARNING, as in the SAS reference run)
 * STAT-CLUSTER-001: Euclidean distances of invented grid points. METHOD=AVERAGE
 * averages the squared distances level by level, so equal heights differ by
 * rounding noise: the merged pair is the exact minimum and a pair within noise
 * of it still marks the level T. WARD prints a R-Square of 1 as 1.00.
 */
options nodate nonumber nocenter linesize=120;
title; footnote;
data pts; call streaminit(4); do i=1 to 24; x=ceil(rand('uniform')*6); y=ceil(rand('uniform')*6); output; end; run;
data dist(type=distance);
 array d{24} d1-d24;
 array xs{24} _temporary_; array ys{24} _temporary_;
 if _n_=1 then do k=1 to 24; set pts point=k; xs{k}=x; ys{k}=y; end;
 do i=1 to 24; do j=1 to 24; d{j}=sqrt((xs{i}-xs{j})**2+(ys{i}-ys{j})**2); end; output; end;
 keep d1-d24; stop;
run;
proc cluster data=dist method=average; run;
proc cluster data=dist method=ward; run;
