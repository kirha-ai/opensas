/* In PROC MEANS/SUMMARY repeated VAR and CLASS statements add up (SAS 9.4
   runs): `var a; var b;` analyzes a and b, `class x; class y;` crosses x and
   y; the one-statement forms `var a b;` and `class x y;` are the same. (A
   repeated BY statement replaces the earlier one.) Invented data. Expected
   output: SAS 9.4 listing of this program. */
data d;
  input a b x $ y $;
  datalines;
1 10 p u
2 20 q v
3 30 p v
;
run;

proc means data=d n mean sum;
  var a;
  var b;
run;

proc means data=d n mean;
  class x;
  class y;
  var a;
run;

proc means data=d n mean sum;
  var a b;
run;
