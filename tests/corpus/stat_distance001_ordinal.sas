/* expect-rc: 1 (the SAS WARNING for the ignored WEIGHT statement)
 * STAT-DISTANCE-001: ORDINAL variables, RANKSCORE= and VAR ORDER=, settled
 * by SAS 9.4 runs of these same steps on invented data. Rank scores:
 * MIDRANK (default) gives tied values their mean rank, INDEX numbers the
 * categories 1, 2, ...; missing (and blank character) values score missing;
 * FREQ counts observations (truncated) and a FREQ < 1 observation scores
 * missing even when its category occurs again; WEIGHT never changes the
 * scores (without standardization it is ignored with a WARNING and is not
 * carried to OUT=); ASCFMT groups character values by formatted value,
 * numeric values are always ordered unformatted; ORDER=DATA scores each
 * observation by its observation number; NOMISS does not change the scores;
 * mixed ORDINAL/INTERVAL levels standardize the scores with STD; an ID
 * value equal to the FREQ variable's name gets the suffix 2. Every
 * number below equals the SAS listing of the same step. Verification: this
 * whole program was run unchanged on SAS 9.4 (2026-11-29); its listing is
 * token-identical to the .txt (every section), and SAS also ended with the
 * one WARNING above (rc 1).
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
%macro show(ds, lab);
data _null_; file print; if _n_=1 then put "=== &lab"; set &ds; put id (a b c d e f g h i) (best12. +1); run;
%mend;
data a;
  input id $ x y c $ fq w;
  datalines;
a 3 1 m 1 1
b 1 2 z 2.7 1
c 3 . m 0 2
d 2 4 . 1 0
e 2 1 z 1 -1
f 5 2 k 3 1
g 1 3 z 1 1
h 4 1 m 2 1
i 4 2 k 1 1
;
proc distance data=a out=o1 method=cityblock shape=square; var ordinal(x); id id; run;
%show(o1, midrank)
proc distance data=a out=o2 method=cityblock shape=square rankscore=index; var ordinal(x); id id; run;
%show(o2, index)
proc distance data=a out=o3 method=cityblock shape=square; var ordinal(x); id id; freq fq; run;
%show(o3, freq midrank)
proc distance data=a out=o4 method=cityblock shape=square rankscore=index; var ordinal(x/order=desc); id id; freq fq; run;
%show(o4, freq index desc)
proc distance data=a out=o5 method=cityblock shape=square; var ordinal(x); id id; weight w; run;
data _null_; file print; set o5(obs=1); put _all_; run;
%show(o5, weight ignored)
proc distance data=a out=o6 method=cityblock shape=square; var ordinal(x/order=desc) ordinal(c); id id; run;
%show(o6, desc and character)
proc distance data=a out=o7 method=cityblock shape=square nomiss; var ordinal(x) ordinal(y); id id; run;
%show(o7, nomiss)
proc format; value $cf 'm'='1' 'z'='1' 'k'='0'; run;
data b; set a; format c $cf.; run;
proc distance data=b out=o8 method=cityblock shape=square; var ordinal(c/order=ascfmt); id id; run;
%show(o8, ascfmt merges)
proc distance data=a out=o9 method=cityblock shape=square; var ordinal(x/order=data); id id; freq fq; run;
%show(o9, data order)
/* The first SAS run's data: standardized ranks (SAS listing, 7 decimals). */
data a1;
  input id $ x c $ fq w;
  datalines;
a 3 m 1 1
b 1 z 2 1
c 3 m 1 2
d . k 1 1
e 2 z 0 1
f 5 k 3 1
g 1 z 1 1
h 4 m 2 1
i 4 k 1 1
;
%macro show7(ds, lab);
data _null_; file print; if _n_=1 then put "=== &lab"; set &ds; put id (a b c d e f g h i) (10.7 +1); run;
%mend;
proc distance data=a1 out=o10 method=euclid shape=square; var ordinal(x) interval(w); id id; run;
%show7(o10, mixed std)
proc distance data=a1 out=o11 method=euclid shape=square; var ordinal(x/std=std); id id; freq fq; run;
%show7(o11, freq std)
/* ID value f equals the FREQ variable f: SAS names that distance f2. */
data a2; set a; rename fq=f; run;
proc distance data=a2 out=o12 method=cityblock shape=square; var ordinal(x); id id; freq f; run;
data _null_; file print; set o12(obs=1); put _all_; run;
