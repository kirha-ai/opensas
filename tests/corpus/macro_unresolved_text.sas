/* BUG-likepercentname: a %name with no macro of that name warns and stays in
   the text (SAS 9.4), in strings, %LET values, parameters, macro functions and
   TITLE alike; its argument list is ordinary text. */
data a;
  input g :$20.;
  datalines;
IG.TRNT
IG.TRTARGET
;
run;
proc sql;
  create table dq as select g from a where g like "IG.TR%TARGET%";
quit;
data _null_; set dq; put "like: " g=; run;
data _null_; x="a%Nomac(1, 2)b"; put x=; run;
data _null_; x="%nomac(unbalanced"; y='%nomac'; put x= y=; run;
data _null_; x="it's %nomac;"; y="50%% %1 of %_x"; put x= / y=; run;
data _null_; x="see %abc: now"; put x=; run;
%let v=p%nomac q;
data _null_; x="&v"; put x=; run;
%macro m(p, k=%nokw);
data _null_; x="&p|&k"; put x=; run;
%mend;
%m(%noarg)
data _null_;
  up="%upcase(a%nomac)";
  len=%length(%nomac);
  str="%str(a%nomac)";
  put up= len= str=;
run;
title "T %nomac T";
data b; n=1; run;
proc print data=b noobs; run;
title Cost as %Sales;
proc print data=b noobs; run;
