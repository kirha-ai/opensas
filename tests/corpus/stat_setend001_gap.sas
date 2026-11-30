/* STAT-SETEND-001 loud gap: SET INDSNAME= (valid SAS 9.4; verified
   `set one(in=a) indsname=d1;` gives d1=WORK.ONE). opensas does not implement
   it, so the step stops with an ERROR and rc 2 instead of leaving d1 blank.
   expect-rc: 2 */
data one; input x @@; datalines;
1 2 3
;
data _null_; put 'BEFORE GAP'; run;
data _null_; set one indsname=d1; put d1=; run;
