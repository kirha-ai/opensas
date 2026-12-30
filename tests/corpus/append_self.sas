/* BUG-appendselfcrash (GH#132) — BASE= and DATA= naming the SAME member.
   SAS 9.4 doubles the data set (NOTE: 1500 observations added); opensas
   iterated the row list it was growing and segfaulted past the first
   reallocation. Every count and sum below is from a real SAS 9.4 run.
   Sizes are over 1000 rows on purpose: a handful of rows hid the bug. */

/* 1: plain self-append -> 3000 rows, the copy follows the originals */
data a; do i=1 to 1500; c=put(i,z5.); output; end; run;
proc append base=a data=a; run;
proc sql; select count(*) as n1, sum(i) as s1 from a; quit;
proc print data=a(firstobs=1499 obs=1502); run;

/* 2: PROC DATASETS APPEND -> 3000 */
data b; do i=1 to 1500; output; end; run;
proc datasets lib=work nolist; append base=b data=b; quit;
proc sql; select count(*) as n2, sum(i) as s2 from b; quit;

/* 3: firstobs=/obs= on DATA= -> 1300 added */
data d; do i=1 to 1500; output; end; run;
proc append base=d data=d(firstobs=101 obs=1400); run;
proc sql; select count(*) as n3, sum(i) as s3 from d; quit;

/* 4: FORCE -> 3000 */
data e; do i=1 to 1500; output; end; run;
proc append base=e data=e force; run;
proc sql; select count(*) as n4, sum(i) as s4 from e; quit;

/* 5: keep= on DATA= with FORCE -> 3000, j missing on the added rows */
data g; do i=1 to 1500; j=-i; output; end; run;
proc append base=g data=g(keep=i) force; run;
proc sql; select count(*) as n5, sum(i) as si5, sum(j) as sj5, nmiss(j) as mj5 from g; quit;

/* 6: twice in a row -> 600, 1200, 2400 */
data k; do i=1 to 600; output; end; run;
proc append base=k data=k; run;
proc append base=k data=k; run;
proc sql; select count(*) as n6, sum(i) as s6 from k; quit;

/* 7: keep= on both sides -> 3000, j missing on the added rows */
data m; do i=1 to 1500; j=-i; output; end; run;
proc append base=m(keep=i) data=m(keep=i); run;
proc sql; select count(*) as n7, sum(i) as si7, nmiss(j) as mj7 from m; quit;

/* 8: where= on BASE= only filters nothing -> 3000 */
data p; do i=1 to 1500; output; end; run;
proc append base=p(where=(i<=1200)) data=p; run;
proc sql; select count(*) as n8, sum(i) as s8 from p; quit;

/* 9: obs=0 on DATA= -> nothing added */
data q; do i=1 to 1500; output; end; run;
proc append base=q data=q(obs=0); run;
proc sql; select count(*) as n9, sum(i) as s9 from q; quit;

/* 10: a two-level BASE= name is still the same member -> 3000 */
data r; do i=1 to 1500; output; end; run;
proc append base=work.r data=r; run;
proc sql; select count(*) as n10, sum(i) as s10 from r; quit;
