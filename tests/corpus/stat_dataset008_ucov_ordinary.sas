/* expect-rc: 1
 * STAT-DATASET-008: CANDISC, DISCRIM and STEPDISC do not read TYPE=UCOV
 * (S154 p. 10893). SAS 9.4 warns "The input TYPE=UCOV DATA= data set is
 * treated as an ordinary SAS data set." and analyses the rows as raw data.
 * Invented data. The listing equals a SAS 9.4 run of this program token
 * for token. ODS EXCLUDE drops the CANDISC PCoef/RCoef tables, whose
 * raw-data digit count (9 vs SAS 10) belongs to the CANDISC listing ticket,
 * not to TYPE=UCOV; DISCRIM (same code path, its raw listing prints Priors
 * 0.50000 where SAS prints 0.5) is covered by the STAT-DATASET-008 test
 * blocks in src/stat/dataset_ucov.zig.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
data g(type=ucov);
 input grp $ x y @@;
 datalines;
A 1 2 A 2 3 A 3 3 A 2 1 A 4 3
B 5 7 B 6 6 B 7 8 B 6 9 B 8 7
;
run;
title 'CANDISC';
proc candisc data=g; class grp; var x y; ods exclude PCoef RCoef; run;
title 'STEPDISC';
proc stepdisc data=g; class grp; var x y; run;
