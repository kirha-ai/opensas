/* SAS 9.4 default YEARCUTOFF=1940 (window 1940-2039). The local manuals
   disagree (1926 vs 1940); a real SAS 9.4 server reports 1940 as the shipped
   default and reads 39 -> 2039, 40 -> 1940 on every surface below. Invented data. */
data _null_;
  a1=input('01JAN39',date7.);   a2=input('01JAN40',date7.);   a3=input('01JAN41',date7.);
  b1=input('1/1/39',mmddyy8.);  b2=input('1/1/40',mmddyy8.);  b3=input('1/1/41',mmddyy8.);
  c1=input('01/01/39',anydtdte.); c2=input('01/01/40',anydtdte.); c3=input('01/01/41',anydtdte.);
  d1='01jan26'd; d2='01jan39'd; d3='01jan40'd; d4='01jan41'd;
  e1=mdy(1,1,26); e2=mdy(1,1,39); e3=mdy(1,1,40); e4=mdy(1,1,41);
  f1=input('390101',yymmdd6.); f2=input('400101',yymmdd6.);
  put 'date7  ' a1 yymmdd10. a2 yymmdd10. a3 yymmdd10.;
  put 'mmddyy ' b1 yymmdd10. b2 yymmdd10. b3 yymmdd10.;
  put 'anydt  ' c1 yymmdd10. c2 yymmdd10. c3 yymmdd10.;
  put 'lit    ' d1 yymmdd10. d2 yymmdd10. d3 yymmdd10. d4 yymmdd10.;
  put 'mdy    ' e1 yymmdd10. e2 yymmdd10. e3 yymmdd10. e4 yymmdd10.;
  put 'yymmdd ' f1 yymmdd10. f2 yymmdd10.;
run;
