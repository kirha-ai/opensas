/* STAT-SASHELP-001: SASHELP.BEI (24,205 rows, Appendix B Figure B.2) and
 * SASHELP.BIRTHWGT (100,000 rows, Figure B.3), published SAS 9.4 sample
 * tables. Expected values come from a SAS 9.4M9 run of this program, not from
 * opensas. */
options nodate nonumber nocenter linesize=120 pagesize=max;
proc contents data=sashelp.bei out=_d(keep=name type length varnum label) noprint; run;
proc sort data=_d; by varnum; run;
data _null_; set _d; put varnum= name= type= length= label=; run;
proc sql;
  create table _t as select Trees, count(*) as N, count(Elevation) as NElev,
         sum(Elevation) as SumElev, sum(Gradient) as SumGrad, count(pH) as NpH,
         sum(pH) as SumpH, sum(Aluminum) as SumAl, min(X) as MinX, max(X) as MaxX,
         min(Y) as MinY, max(Y) as MaxY
    from sashelp.bei group by Trees order by Trees;
quit;
data _null_; set _t; put Trees= N= NElev= SumElev= SumGrad=; put NpH= SumpH= SumAl= MinX= MaxX= MinY= MaxY=; run;
data _null_; set sashelp.bei end=e;
  if _n_ in (1, 3604, 3605, 24205) then put _n_= X= Y= Elevation= Gradient= Calcium= pH= Trees=;
  if e then put 'NOBS ' _n_=;
run;
proc contents data=sashelp.birthwgt out=_b(keep=name type length varnum label) noprint; run;
proc sort data=_b; by varnum; run;
data _null_; set _b; put varnum= name= type= length= label=; run;
data _null_; set sashelp.birthwgt(obs=5);
  put _n_= LowBirthWgt= Married= AgeGroup= Race= Drinking= Death= Smoking= SomeCollege=;
run;
proc sql;
  create table _r as select Race, Death, count(*) as N, sum(AgeGroup) as SumAge
    from sashelp.birthwgt group by Race, Death order by Race, Death;
quit;
data _null_; set _r; put Race= Death= N= SumAge=; run;
