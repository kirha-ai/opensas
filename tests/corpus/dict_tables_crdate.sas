/* FEAT-dictcrdate (GH#130): DICTIONARY.TABLES / SASHELP.VTABLE carry CRDATE
   and MODATE (numeric datetimes, format DATETIME., labels 'Date Created' /
   'Date Modified'), equal to ATTRN(dsid,'CRDTE'/'MODTE') and to CONTENTS OUT=.
   The values are wall-clock times, so the checks are structural; each one
   printed below is 1 in SAS 9.4 too. Before: "columns were not found ...
   crdate". Invented data. */
options nodate nonumber nocenter;
data a; x=1; run;
data b; y=2; z=3; run;
proc sql;
title 'T1 select by name';
select memname, crdate > '01JAN2020:00:00:00'dt as cr_recent, modate >= crdate as mo_ge_cr,
       nobs, nvar
  from dictionary.tables where libname='WORK' and memname in ('A','B') order by memname;
title 'T2 sashelp.vtable agrees';
create table dt as select memname, crdate, modate from dictionary.tables where libname='WORK' and memname in ('A','B');
create table vt2 as select memname, crdate, modate from sashelp.vtable where libname='WORK' and memname in ('A','B');
select t.memname, t.crdate = v.crdate as same_cr, t.modate = v.modate as same_mo
  from dt t, vt2 v where t.memname=v.memname order by t.memname;
title 'T3 an in-place change moves MODATE only';
insert into a values(5);
create table after as select memname, crdate, modate, nobs from dictionary.tables where libname='WORK' and memname='A';
select t.crdate = b.crdate as cr_kept, t.modate >= b.modate as mo_not_back, t.nobs
  from after t, dt b where t.memname=b.memname;
quit;
title;
data vt; set sashelp.vtable; where libname='WORK' and memname='A'; keep memname crdate modate; run;
proc contents data=vt out=cv(keep=name type length format label) noprint; run;
proc contents data=a out=co(keep=crdate modate) noprint; run;
title 'T4 column attributes';
proc print data=cv noobs; where name in ('crdate','modate'); run;
title 'T5 ATTRN and CONTENTS OUT= agree';
data chk;
  dsid=open('work.a'); cr=attrn(dsid,'CRDTE'); mo=attrn(dsid,'MODTE'); rc=close(dsid);
  set co(obs=1); set vt;
  attrn_eq_contents = (cr=crdate and mo=modate);
  set vt(rename=(crdate=vcr modate=vmo));
  attrn_eq_dict = (cr=vcr and mo=vmo);
  cr_nonmissing = (cr > 0);
  keep attrn_eq_contents attrn_eq_dict cr_nonmissing;
run;
proc print data=chk noobs; run;
title 'T6 DICTIONARY.MEMBERS has no CRDATE';
proc sql; select count(*) as n from dictionary.members where libname='WORK' and memname='A'; quit;
