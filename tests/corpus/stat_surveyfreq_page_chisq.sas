/* STAT-SURVEYFREQ-001: PAGE with CHISQ on the table whose design correction
   is not positive (test not computable): the Rao-Scott table starts a page
   headed by the table's name. Expected listing: real SAS 9.4 / SAS/STAT 15.4
   run of this program (batched reference run, 2026-11-29). Data: invented,
   generated in the step. */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
data survey;
do state=1 to 2;
do school=1 to 4;
do id=1 to 6;
response=1+mod(id+school,3);
schooltype=1+mod(school,2);
samplingweight=2+state+school/10;
output;
end;
end;
end;
run;
title 'S1 PAGECHISQ'; proc surveyfreq data=survey page; strata state; cluster school; weight samplingweight; tables schooltype*response / row chisq; run;
