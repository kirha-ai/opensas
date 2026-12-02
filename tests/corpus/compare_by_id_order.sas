/* GAP-comparemore: PROC COMPARE with BY groups, ID DESCENDING and ID
   NOTSORTED. Every S / R line below is what SAS 9.4 M9 writes for this
   program (S: &SYSINFO; R: the OUT= rows with OUTALL). BY groups found in
   both data sets are compared; a group only in the base sets 256 and 64, one
   only in the comparison 512 and 128, and writes no OUT= row; BY variable
   attributes count for the format and label bits. DIF and PERCENT rows number
   the matched pairs inside each BY group. ID DESCENDING matches in
   descending order. ID NOTSORTED pairs the observations one to one, and the
   extra trailing observations belong to one side only. */
options nodate nonumber nocenter ls=200;
%macro cmp(tag, b, c, stmts);
proc compare base=&b compare=&c out=_o outall noprint; &stmts run;
%let s=&sysinfo;
data _null_; put "S &tag &s"; run;
data _null_; set _o; put "R &tag " _type_ _obs_ g= id= x=; run;
%mend;
data g1; input g $ id x @@; datalines;
a 1 10 a 2 20 b 1 30 c 1 40 c 2 50
;
data g2; input g $ id x @@; datalines;
a 1 10 a 2 21 c 1 40 c 3 50 d 1 60
;
data g3; set g2; if g='a'; run;
data g1b; set g1; label g='Group'; format g $5.; run;
data e1; set g1; stop; run;
%cmp(y1, g1, g2, by g;)
%cmp(y2, g1, g2, by g; id id;)
%cmp(y3, g1, g3, by g;)
%cmp(y4, g3, g1, by g;)
%cmp(y5, g1, g1, by g;)
%cmp(y6, g1b, g1, by g;)
%cmp(m7, g1, e1, by g;)
%cmp(m8, g1, g2, by g; var x;)
data h1; input g $ id x @@; datalines;
a 2 20 a 1 10 b 3 30 b 1 40
;
data h2; input g $ id x @@; datalines;
a 2 20 a 1 11 b 2 30 b 1 40
;
%cmp(m3, h1, h2, by g; id descending id;)
data h4; input g $ id x @@; datalines;
b 1 40 a 1 10
;
%cmp(m5, h4, h4, by descending g;)
%macro cmpn(tag, b, c, stmts);
proc compare base=&b compare=&c out=_o outall noprint; &stmts run;
%let s=&sysinfo;
data _null_; put "S &tag &s"; run;
data _null_; set _o; put "R &tag " _type_ _obs_ id= x=; run;
%mend;
data b1d; input id x @@; datalines;
4 40 3 30 2 20 1 10
;
data c1d; input id x @@; datalines;
5 50 3 30 2 21 1 10
;
%cmpn(d1, b1d, c1d, id descending id;)
data b2; input id x @@; datalines;
3 30 1 10 2 20 4 40
;
%cmpn(n4, b2, b2, id id notsorted;)
data n3; input id x @@; datalines;
3 30 1 10 2 20
;
data n4; input id x @@; datalines;
3 30 1 10 2 21 4 40
;
%cmpn(m1, n3, n4, id id notsorted;)
%cmpn(m2, n4, n3, id id notsorted;)
data i1; input a b x @@; datalines;
1 2 10 1 1 20 2 5 30
;
data i2; input a b x @@; datalines;
1 2 10 1 1 21 2 4 30
;
proc compare base=i1 compare=i2 out=_o outall noprint; id a descending b; run;
%let s=&sysinfo;
data _null_; put "S m9 &s"; run;
data _null_; set _o; put "R m9 " _type_ _obs_ a= b= x=; run;
data bdup; input id x @@; datalines;
1 10 1 11 2 20 3 30
;
data cdup; input id x @@; datalines;
1 10 2 20 2 22 3 30
;
%cmpn(k1, bdup, cdup, id id;)
