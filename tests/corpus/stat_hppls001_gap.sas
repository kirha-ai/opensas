/* expect-rc: 2
 * STAT-HPPLS-001: valid PROC HPPLS requests owned by later tickets stay loud
 * D-009 gaps and print nothing: here the PARTITION statement (test set
 * validation, STAT-HPPLS-007 / STAT-HPPLS-005). CVTEST, OUTPUT, CLASS,
 * other METHOD= values, scaling and display options are pinned in
 * src/stat/hppls_tests.zig through the captured reporter. Invented data.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
data t;
input y x1 x2 role $;
datalines;
1 1 2 TRAIN
3 2 1 TEST
2 3 5 TRAIN
4 4 3 TEST
6 5 4 TRAIN
;
proc hppls data=t nfac=1;
model y = x1 x2;
partition rolevar=role(train='TRAIN' test='TEST');
run;
