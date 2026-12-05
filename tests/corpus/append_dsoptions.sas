/* PROC APPEND and PROC DATASETS APPEND take data set options on DATA= and
   BASE= (Procedures Guide, APPEND, printed p.110; behaviour from SAS 9.4 runs).
   DATA=: keep=/drop=/rename=/where=/obs=/firstobs= and the WHERE statement
   restrict what is appended. Existing BASE=: keep=/drop=/rename= only change
   how APPEND sees its variables; where=/obs= change nothing. New BASE=:
   keep=/drop=/rename=/where=/label= apply, obs= does not. Invented data. */
data items;
  length c $3;
  input x y c $;
  datalines;
1 10 aa
2 20 bb
3 30 cc
;
run;
proc append base=empty data=items(obs=0); run;
proc append base=empty data=items(where=(x>1) obs=1); run;
proc print data=empty; run;

data o; length c $3; x=100; y=1000; c='zz'; run;
proc append base=o data=items(firstobs=2); where x<3; run;
proc append base=o data=items(keep=x obs=1); run;
proc append base=o(drop=y) data=items(drop=y obs=1); run;
proc append base=o(rename=(y=w) where=(x>9999) obs=1) data=items(rename=(y=w) firstobs=3); run;
proc datasets nolist; append base=o(keep=c x) data=items(keep=c x where=(x=2)); quit;
proc print data=o; run;

proc append base=new(where=(w>10) drop=x rename=(y=w) obs=1) data=items; run;
proc print data=new; run;
