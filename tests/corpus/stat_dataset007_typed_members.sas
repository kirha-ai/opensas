/* STAT-DATASET-007: TYPE=SSCP / TYPE=TREE / TYPE=UCORR members written by a
 * DATA step keep their type (S154 pp. 10891-10893); PROC SORT OUT= keeps it,
 * a DATA step SET copy does not; PROC TREE reads a TYPE=TREE member (the
 * layout VARCLUS/CLUSTER OUTTREE= write: _NAME_, _PARENT_, _NCL_, _HEIGHT_).
 * Expected lines come from one SAS 9.4 run of this exact program. Invented data.
 */
options nodate nonumber nocenter linesize=120 pagesize=max;
data ss(type=sscp);
  input _type_ $ _name_ $ Intercept x y;
  datalines;
SSCP Intercept 3 6 9
SSCP x 6 14 20
SSCP y 9 20 29
N . 3 3 3
;
data uc(type=ucorr);
  input _type_ $ _name_ $ x y;
  datalines;
USTD . 2.1602 3.1091
N . 3 3
UCORR x 1 0.9965
UCORR y 0.9965 1
;
data tr(type=tree);
  length _name_ _parent_ $8;
  input _name_ $ _parent_ $ _ncl_ _height_;
  datalines;
a CL2 3 0
b CL2 3 0
c CL1 3 0
CL2 CL1 2 1
CL1 . 1 3
;
proc sort data=uc out=ucs; by _type_; run;
data uccopy; set uc; run;
proc tree data=tr out=part nclusters=2 noprint; run;
data _null_;
  file print;
  length ds $8 t $8 line $100;
  do ds = 'ss', 'uc', 'tr', 'ucs', 'uccopy';
    d = open(ds); t = attrc(d, 'TYPE'); n = attrn(d, 'NOBS'); rc = close(d);
    line = catx('|', ds, t, n); put line;
  end;
  do until (eof);
    set part end=eof;
    line = catx('|', _name_, cluster, clusname); put line;
  end;
  stop;
run;
