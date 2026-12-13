/* GAP-comparemore: no BY variable is in the comparison data set. SAS notes
   "None of the BY variables are found in the comparison data set ... The
   whole of the comparison data set will be compared with each BY group in
   the base data set" and does so: observations pair by position (or by ID)
   inside each base BY group against all of the comparison data set; OUT=
   rows carry the base group's BY values. &SYSINFO: 1024 for the BY
   variable only in the base (none with a VAR statement), 64 / 128 for
   observations left over on either side, never 256 / 512. Values are those
   SAS 9.4 reports. */
data b1; input g h x y; datalines;
1 1 1 10
1 1 2 20
2 1 1 10
2 2 2 20
3 1 1 10
;
data c1; input h x y; datalines;
1 1 10
1 2 20
2 2 20
;
%macro cmp(tag, base, comp, stmts);
proc compare base=&base compare=&comp out=_o outall noprint; &stmts; run;
%let s=&sysinfo;
data _null_; put "S &tag &s"; run;
data _null_; set _o; put "R &tag " _type_ _obs_ (_all_)(=); run;
%mend;
%cmp(bypos, b1, c1, by g)
%cmp(byid, b1, c1, %str(by g; id x))
data c4; input x y; datalines;
1 10
2 20
;
data b4; input g x y; datalines;
1 1 10
1 2 20
2 1 10
2 2 20
;
%cmp(equal, b4, c4, by g)
%cmp(var, b4, c4, %str(by g; var x y))
%cmp(notsorted, b4, c4, by g notsorted)
data c8; input x y; datalines;
1 10
;
%cmp(short, b4, c8, by g)
data c9; stop; x=.; y=.; run;
%cmp(empty, b4, c9, by g)
