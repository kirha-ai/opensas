/* STAT-SASHELP-003: SASHELP.BWEIGHT, CLASS and COMET are the published SAS 9.4
 * sample tables (Appendix B, Figures B.7-B.9, PDF pp.10906-10909). Expected
 * values come from a SAS 9.4M9 run of this program, not from opensas. */
options nodate nonumber nocenter linesize=120 pagesize=max;
%macro desc(m);
proc contents data=sashelp.&m out=_d(keep=name type length varnum label) noprint; run;
proc sort data=_d; by varnum; run;
data _null_; set _d; put name= type= length= varnum= label=; run;
%mend;
%desc(bweight) %desc(class) %desc(comet)
proc sql;
  create table _b as select count(*) as N, sum(Weight) as W, min(Weight) as MinW, max(Weight) as MaxW,
         sum(MomAge) as Age, min(MomAge) as MinAge, max(MomAge) as MaxAge, sum(CigsPerDay) as Cigs,
         max(CigsPerDay) as MaxCigs, sum(MomWtGain) as Gain, min(MomWtGain) as MinGain,
         max(MomWtGain) as MaxGain, nmiss(Weight) as NMiss from sashelp.bweight;
  create table _bl as select Black, Married, Boy, MomSmoke, count(*) as N, sum(Weight) as W
    from sashelp.bweight group by Black, Married, Boy, MomSmoke order by Black, Married, Boy, MomSmoke;
  create table _bv as select Visit, MomEdLevel, count(*) as N from sashelp.bweight
    group by Visit, MomEdLevel order by Visit, MomEdLevel;
  create table _c as select Dose, count(*) as N, count(distinct Rat) as Rats,
         count(distinct Sample) as Samples, sum(Length) as L, min(Length) as MinL, max(Length) as MaxL
    from sashelp.comet group by Dose order by Dose;
  create table _s as select Sex, count(*) as N, sum(Height) as H, sum(Weight) as W
    from sashelp.class group by Sex order by Sex;
quit;
data _null_; set _b; put N= W= MinW= MaxW= Age= MinAge= MaxAge=; put Cigs= MaxCigs= Gain= MinGain= MaxGain= NMiss=; run;
data _null_; set _bl; put Black= Married= Boy= MomSmoke= N= W=; run;
data _null_; set _bv; put Visit= MomEdLevel= N=; run;
data _null_; set _c; put Dose= N= Rats= Samples= L= MinL= MaxL=; run;
data _null_; set _s; put Sex= N= H= W=; run;
data _null_; set sashelp.bweight; if _n_ in (1, 2, 5, 25000, 50000) then put _n_= Weight= Black= Married= Boy= MomAge= MomSmoke= CigsPerDay= MomWtGain= Visit= MomEdLevel=; run;
data _null_; set sashelp.comet; if _n_ in (1, 5, 2000, 4050) then put _n_= Dose= Rat= Sample= Length=; run;
data _null_; set sashelp.class; if _n_ in (1, 19) then put _n_= Name= Sex= Age= Height= Weight=; run;
