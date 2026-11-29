/* STAT-SETEND-001 loud gap: NOBS= in a step with two SET statements. SAS 9.4
   keeps each NOBS= at its own statement's count (n2=2 on every iteration of
   this step); opensas shares one obs-count helper across statements, so the
   step stops with an ERROR and rc 2 instead of printing a wrong count.
   expect-rc: 2 */
data one; input x @@; datalines;
1 2 3
;
data two; input y @@; datalines;
10 20
;
data _null_; put 'BEFORE GAP'; run;
data _null_; if _n_=1 then set two nobs=n2; set one nobs=n1; put n1= n2=; run;
