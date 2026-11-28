/* STAT-SASHELP-002: SASHELP.BMIMEN, BURROWS and BMT are the published SAS 9.4
 * sample tables (Appendix B, Figures B.4-B.6, PDF pp.10902-10906). Expected
 * values come from a SAS 9.4M9 run of this program, not from opensas. */
options nodate nonumber nocenter linesize=120 pagesize=max;
%macro desc(m);
proc contents data=sashelp.&m out=_d(keep=name type length varnum label) noprint; run;
proc sort data=_d; by varnum; run;
data _null_; set _d; put name= type= length= varnum= label=; run;
%mend;
%desc(bmimen) %desc(burrows) %desc(bmt)
proc sql;
  create table _m as select count(*) as N, sum(Age) as A, min(Age) as MinA, max(Age) as MaxA,
         sum(BMI) as B, min(BMI) as MinB, max(BMI) as MaxB, nmiss(BMI) as NMiss from sashelp.bmimen;
  create table _bs as select Status, Watershed, count(*) as N, sum(ID) as IDs, sum(Z) as Z
    from sashelp.burrows group by Status, Watershed order by Status, Watershed;
  create table _bc as select Burrow, BurrowCount, count(*) as N, nmiss(Elevation) as MissE,
         sum(Elevation) as E, sum(Slope) as S, sum(PercentRock) as R, sum(PercentShrub) as Sh,
         max(Dew) as MaxDew, nmiss(Dew) as MissDew
    from sashelp.burrows group by Burrow, BurrowCount order by Burrow, BurrowCount;
  create table _bx as select count(*) as N, nmiss(X) as MissX, nmiss(Y) as MissY, min(X) as MinX,
         max(X) as MaxX, min(Y) as MinY, max(Y) as MaxY, min(Aspect) as MinAsp, max(Aspect) as MaxAsp
    from sashelp.burrows;
  create table _t as select Group, Status, count(*) as N, sum(T) as T, min(T) as MinT, max(T) as MaxT
    from sashelp.bmt group by Group, Status order by Group, Status;
quit;
data _null_; set _m; put N= A= MinA= MaxA= B= MinB= MaxB= NMiss=; run;
data _null_; set _bs; put Status= Watershed= N= IDs= Z=; run;
data _null_; set _bc; put Burrow= BurrowCount= N= MissE= E= S= R= Sh= MaxDew= MissDew=; run;
data _null_; set _bx; put N= MissX= MissY= MinX= MaxX= MinY= MaxY= MinAsp= MaxAsp=; run;
data _null_; set _t; put Group= Status= N= T= MinT= MaxT=; run;
data _null_; set sashelp.bmimen; if _n_ in (1, 2, 1000, 3264) then put _n_= Age= BMI=; run;
data _null_; set sashelp.burrows; if _n_ in (1, 2090, 2091, 2092, 24591) then do;
  put _n_= ID= X= Y= Z= Status= Watershed=; put BurrowCount= Elevation= Aspect= Slope= Dew= PercentRock= PercentShrub= Burrow=;
end; run;
data _null_; set sashelp.bmt; if _n_ in (1, 38, 39, 137) then put _n_= Group= T= Status=; run;
