/* expect-rc: 1
 * STAT-TREE-001: PROC TREE roles and options on an invented five-leaf tree
 * (CLUSTER-style _NAME_ _PARENT_ _NCL_ _FREQ_ _HEIGHT_): NCLUSTERS= (every
 * level, more than the leaves, repeated, truncated), LEVEL= (between and on a
 * height, dissimilarity _HEIGHT_, similarity _RSQ_ by HEIGHT= and HEIGHT=NCL),
 * DOCK= with _FREQ_ and FREQ (all clusters docked: WARNING), COPY (repeated,
 * already written: WARNING), ID (character, numeric), BY groups with a
 * multiway tree and a single-child node, DATA= defaulting to the last data
 * set, no _NCL_ (height order, WARNING) and no _NCL_/_HEIGHT_ (path length,
 * WARNING), missing NAME, missing leaf/internal FREQ, two roots, reversed
 * input order. Rows are written with PUT (PROC PRINT layout is STAT-PRINT-001). Expected
 * listing: SAS 9.4 output of this program (its warnings give SAS rc 1);
 * blank lines follow the opensas listing convention.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
data t1;
  length _name_ _parent_ $8;
  input _name_ $ _parent_ $ _ncl_ _freq_ _height_ x w idv $ nid;
  datalines;
a CL4 5 1 0 11 2 ia 101
b CL4 5 1 0 12 1 ib 102
c CL3 5 1 0 13 1 ic 103
d CL2 5 1 0 14 3 id 104
e CL3 5 1 0 15 1 ie 105
CL4 CL2 4 2 1 . . . .
CL3 CL1 3 2 2 . . . .
CL2 CL1 2 3 3 . . . .
CL1 . 1 5 4 . . . .
;
run;

proc tree data=t1 nclusters=1 out=o noprint;  run;
data _null_; set o; file print; if _n_=1 then put "CASE 1"; put (_name_ cluster clusname) (=); run;

proc tree data=t1 nclusters=2 out=o noprint;  run;
data _null_; set o; file print; if _n_=1 then put "CASE 2"; put (_name_ cluster clusname) (=); run;

proc tree data=t1 nclusters=3 out=o noprint;  run;
data _null_; set o; file print; if _n_=1 then put "CASE 3"; put (_name_ cluster clusname) (=); run;

proc tree data=t1 nclusters=4 out=o noprint;  run;
data _null_; set o; file print; if _n_=1 then put "CASE 4"; put (_name_ cluster clusname) (=); run;

proc tree data=t1 nclusters=5 out=o noprint;  run;
data _null_; set o; file print; if _n_=1 then put "CASE 5"; put (_name_ cluster clusname) (=); run;

proc tree data=t1 nclusters=9 out=o noprint;  run;
data _null_; set o; file print; if _n_=1 then put "CASE 6"; put (_name_ cluster clusname) (=); run;

proc tree data=t1 level=2.5 out=o noprint;  run;
data _null_; set o; file print; if _n_=1 then put "CASE 7"; put (_name_ cluster clusname) (=); run;

proc tree data=t1 level=2 out=o noprint;  run;
data _null_; set o; file print; if _n_=1 then put "CASE 8"; put (_name_ cluster clusname) (=); run;

proc tree data=t1 level=0 out=o noprint;  run;
data _null_; set o; file print; if _n_=1 then put "CASE 9"; put (_name_ cluster clusname) (=); run;

proc tree data=t1 nclusters=2 dock=2 out=o noprint;  run;
data _null_; set o; file print; if _n_=1 then put "CASE 10"; put (_name_ cluster clusname) (=); run;

proc tree data=t1 nclusters=3 out=o noprint; copy x w; run;
data _null_; set o; file print; if _n_=1 then put "CASE 12"; put (_name_ x w cluster clusname) (=); run;

proc tree data=t1 nclusters=3 out=o noprint; id idv; run;
data _null_; set o; file print; if _n_=1 then put "CASE 13"; put (idv cluster clusname) (=); run;

proc tree data=t1 nclusters=2 dock=2 out=o noprint; freq w; run;
data _null_; set o; file print; if _n_=1 then put "CASE 14"; put (_name_ cluster clusname) (=); run;

proc tree data=t1 nclusters=2 nclusters=3 out=o noprint;  run;
data _null_; set o; file print; if _n_=1 then put "CASE 15"; put (_name_ cluster clusname) (=); run;

proc tree data=t1 height=ncl level=3 out=o noprint;  run;
data _null_; set o; file print; if _n_=1 then put "CASE 17"; put (_name_ cluster clusname) (=); run;

proc tree data=t1 nclusters=3 out=o noprint; id idv; copy x idv _ncl_; run;
data _null_; set o; file print; if _n_=1 then put "CASE 21"; put (idv x _ncl_ cluster clusname) (=); run;

proc tree data=t1 nclusters=3 out=o noprint; copy x; copy w; run;
data _null_; set o; file print; if _n_=1 then put "CASE 22"; put (_name_ x w cluster clusname) (=); run;

proc tree data=t1 nclusters=3 out=o noprint; id nid; copy idv; freq w; run;
data _null_; set o; file print; if _n_=1 then put "CASE 45"; put (nid idv cluster clusname) (=); run;

proc tree data=t1 nclusters=2.7 out=o noprint;  run;
data _null_; set o; file print; if _n_=1 then put "CASE 52"; put (_name_ cluster clusname) (=); run;

proc tree data=t1 n=3 dock=-1 out=o noprint;  run;
data _null_; set o; file print; if _n_=1 then put "CASE 54"; put (_name_ cluster clusname) (=); run;
data t3; set t1(drop=_ncl_ _freq_); run;
 proc tree data=t3 nclusters=3 out=o noprint; run; data _null_; set o; file print; if _n_=1 then put "CASE 25"; put (_name_ cluster clusname) (=); run;
data t4; set t1(drop=_ncl_ _height_); run;
 proc tree data=t4 nclusters=3 out=o noprint; run; data _null_; set o; file print; if _n_=1 then put "CASE 26"; put (_name_ cluster clusname) (=); run;
data t5; set t1; if _name_='CL1' then delete; if _name_ in ('CL2','CL3') then _parent_=' '; run;
 proc tree data=t5 nclusters=1 out=o noprint; run; data _null_; set o; file print; if _n_=1 then put "CASE 27"; put (_name_ cluster clusname) (=); run;
data t7; set t1; obs=_n_; run;
proc sort data=t7; by descending obs; run;
 proc tree data=t7 nclusters=3 out=o noprint; run; data _null_; set o; file print; if _n_=1 then put "CASE 29"; put (_name_ cluster clusname) (=); run;
data t8; set t1; g=1; output; g=2; if _name_ in ('a','b') then _parent_='CL3'; output; run;
data t8; set t8; if g=2 and _name_='CL4' then delete; run;
proc sort data=t8; by g; run;
 proc tree data=t8 nclusters=3 out=o noprint; by g; copy x; run; data _null_; set o; file print; if _n_=1 then put "CASE 30"; put (g _name_ x cluster clusname) (=); run;
data t9; set t1; _rsq_ = 1 - _height_/4; run;
 proc tree data=t9 height=rsq level=0.6 out=o noprint; run; data _null_; set o; file print; if _n_=1 then put "CASE 32"; put (_name_ cluster clusname) (=); run;
 proc tree data=t9 h=r level=0.6 similar out=o noprint; run; data _null_; set o; file print; if _n_=1 then put "CASE 55"; put (_name_ cluster clusname) (=); run;
 proc tree data=t1 level=2.5 dis out=o noprint; run; data _null_; set o; file print; if _n_=1 then put "CASE 56"; put (_name_ cluster clusname) (=); run;
data m1; set t1; if _name_='d' then _name_=' '; run;
 proc tree data=m1 nclusters=2 out=o noprint; run; data _null_; set o; file print; if _n_=1 then put "CASE 40"; put (_name_ cluster clusname) (=); run;
data m2; set t1; if _name_='c' then _freq_=.; run;
 proc tree data=m2 nclusters=3 dock=1 out=o noprint; run; data _null_; set o; file print; if _n_=1 then put "CASE 41"; put (_name_ cluster clusname) (=); run;
data m3; set t1; if _name_='CL4' then _freq_=.; run;
 proc tree data=m3 nclusters=2 dock=2 out=o noprint; run; data _null_; set o; file print; if _n_=1 then put "CASE 42"; put (_name_ cluster clusname) (=); run;
data t2; set t1; if _n_ in (1,3) then call missing(_freq_); if _n_=4 then _freq_=0; if _n_=2 then _name_=' '; run;
 proc tree data=t2 nclusters=3 dock=0 out=o noprint; run; data _null_; set o; file print; if _n_=1 then put "CASE 24"; put (_name_ cluster clusname) (=); run;
data t9b; set t1; w2=w; if _name_='CL1' then w2=99; run;
 proc tree data=t9b nclusters=2 dock=3 out=o noprint; freq w2; run; data _null_; set o; file print; if _n_=1 then put "CASE 51"; put (_name_ cluster clusname) (=); run;
data last; set t1; run;
 proc tree nclusters=2 out=o4 noprint; run; data _null_; set o4; file print; if _n_=1 then put "CASE 48"; put (_name_ cluster clusname) (=); run;
 proc tree data=t1 nclusters=3 noprint; run;
data _null_; set o4; file print; length t $1; ln=vlength(clusname); lc=vlength(_name_); t=vtype(cluster); put 'CASE 48 ATTR ' ln= lc= t=; stop; run;
