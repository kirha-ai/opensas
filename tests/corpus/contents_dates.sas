/* GAP-sysinfometa: CONTENTS OUT= CRDATE and MODATE are the member's own
   dates, not the time of the CONTENTS step. Expected relations from SAS 9.4 M9:
   an in-place change keeps CRDATE and moves MODATE; PROC SORT in place and a
   replacement start both again. */
%macro mk(n);
data &n; do x=2,1; output; end; run;
%mend;
%mk(keep) %mk(ins) %mk(upd) %mk(del) %mk(alt) %mk(app) %mk(none)
%mk(sortin) %mk(lab) %mk(modi) %mk(repl) %mk(chg) %mk(src)
data _null_;
  t0 = datetime();
  call symputx('t0', t0);
  /* let two seconds pass */
  do until (datetime() >= t0 + 2);
  end;
run;
proc sql;
  insert into ins values(5);
  update upd set x = x + 1;
  delete from del where x = 1;
  alter table alt add y num;
quit;
proc append base=app data=src; run;
proc append base=none data=src(where=(x > 99)); run;
proc sort data=sortin; by x; run;
proc sort data=src out=sortout; by x; run;
proc datasets lib=work nolist;
  modify lab(label='z');
  change chg=chg2;
  run;
quit;
data modi; modify modi; x = x + 1; run;
data repl; set repl; run;
%macro c(d);
proc contents data=&d out=o noprint; run;
data _null_;
  set o(obs=1);
  created = (crdate - &t0 > 1);
  modified = (modate - &t0 > 1);
  put "&d " created= modified=;
run;
%mend;
%c(keep)
%c(ins)
%c(upd)
%c(del)
%c(alt)
%c(app)
%c(none)
%c(sortin)
%c(sortout)
%c(lab)
%c(modi)
%c(repl)
%c(chg2)
