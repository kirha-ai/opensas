/* STAT-SURVEYREG-001: CLASS levels are the formatted values for w.d,
 * BESTw., DATEw., MONYYw., $w. and VALUE formats with a width; formats
 * group values into one level, and the untrimmed formatted text orders the
 * levels (right-aligned numbers sort by magnitude) (p.10114, p.10125).
 * Invented data. Expected text: the SAS 9.4 listing of this program.
 */
options nodate nonumber nocenter linesize=160 pagesize=500;
ods graphics off;
data c;
input y x k kc $ dt;
datalines;
3 1 9 alpha 21000
4 2 10 alpine 21001
6 3 1.2 beta 21400
7 1 1.4 bert 21401
2 2 10 alpha 21000
6 4 9 beta 21400
5 1 1.2 alpine 21001
8 3 1.4 bert 21401
;
proc format;
value kf 1-5='low' 6-high='high';
value $cf 'a'-'az'='A group' other='Other';
run;
title 'w.d format';
proc surveyreg data=c; class k; format k 8.2; model y=x k/solution; run;
title 'w. format grouping values';
proc surveyreg data=c; class k; format k 3.; model y=x k/solution; run;
title 'BEST4. format';
proc surveyreg data=c; class k; format k best4.; model y=x k/solution; run;
title '$3. format';
proc surveyreg data=c; class kc; format kc $3.; model y=x kc/solution; run;
title 'DATE9. format';
proc surveyreg data=c; class dt; format dt date9.; model y=x dt/solution; run;
title 'MONYY7. format';
proc surveyreg data=c; class dt; format dt monyy7.; model y=x dt/solution; run;
title 'VALUE format with a width';
proc surveyreg data=c; class k; format k kf2.; model y=x k/solution; run;
title 'Character VALUE format with a width';
proc surveyreg data=c; class kc; format kc $cf3.; model y=x kc/solution; run;
