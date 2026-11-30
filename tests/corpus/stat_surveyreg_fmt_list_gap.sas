/* expect-rc: 2
 * STAT-SURVEYREG-001: STRATA / LIST for a formatted STRATA variable stays a
 * loud gap (one SAS sample: the formatted column is left-aligned, its
 * offset rule is not settled). Invented data.
 */
options nodate nonumber nocenter linesize=160;
ods graphics off;
data base;
input st cl w y x g $;
datalines;
1 1 2 3 1 c
1 1 2 5 2 b
1 1 2 4 3 a
1 2 3 4 2 b
1 2 3 7 4 b
1 2 3 5 3 a
2 3 1 9 5 c
2 3 1 6 4 b
2 3 1 8 6 a
2 4 2 9 7 c
2 4 2 8 5 b
2 4 2 12 8 a
;
proc format;
value stf 1-2='all';
run;
proc surveyreg data=base total=10;
format st stf.;
strata st / list;
cluster cl;
weight w;
model y = x;
run;
