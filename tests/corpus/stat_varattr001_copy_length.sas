/* STAT-VARATTR-001: the length of a character variable first defined by
   assigning another character variable is the source's length, however the
   source got it (LENGTH, ATTRIB, literal, creating FORMAT/INFORMAT, SET,
   formatted and list INPUT, an earlier copy), through parentheses, inside DO
   and a dead IF branch; later stores truncate at it. Every expected value
   is from a SAS 9.4 run of these exact statements. */
data src; length q $6; q='abcdef'; run;
data _null_;
  x=1; length q1 $3; y1=q1; l1=vlength(y1); t1=vtype(y1);
  q2='ab'; y2=q2; l2=vlength(y2);
  attrib q3 length=$4; y3=q3; l3=vlength(y3);
  format q4 $5.; y4=q4; l4=vlength(y4); t4=vtype(q4);
  informat q5 $7.; y5=q5; l5=vlength(y5); t5=vtype(q5);
  length q6 $3; y6=(q6); l6=vlength(y6);
  length q7 $3; y7=((q7)); l7=vlength(y7);
  length q8 $3; y8=q8; y8='abcdefgh'; l8=vlength(y8);
  length q9 $3; y9=q9||''; l9=vlength(y9);
  length q11 $3; z11=q11; y11=z11; l11=vlength(y11);
  length q12 $3; if 0 then y12=q12; l12=vlength(y12);
  put 'R1 ' l1= t1= l2= l3= l4= t4= l5= t5= l6= l7= l8= y8= l9= l11= l12=;
run;
data _null_;
  set src; y=q; l=vlength(y); put 'R2 ' l=;
run;
data _null_;
  input q $ 1-5 r $; y=q; z=r; ly=vlength(y); lz=vlength(z); put 'R3 ' ly= lz=;
datalines;
abcde xyz
;
data _null_;
  input q $3.; y=q; ly=vlength(y); put 'R4 ' ly=;
datalines;
abc
;
data _null_;
  format q $5.; q='abcdefgh'; y=q; ly=vlength(y); lq=vlength(q); put 'R5 ' lq= ly= q= y=;
run;
data _null_;
  input q $ r $; lq=vlength(q); y=r; ly=vlength(y); put 'P1 ' lq= ly=;
datalines;
abc xyz
;
data _null_;
  q='ab'; format q $10.; y=q; ly=vlength(y); lq=vlength(q); put 'P2 ' lq= ly=;
run;
data _null_;
  length q $3; do i=1 to 1; y=q; end; ly=vlength(y); put 'P3 ' ly=;
  length w $4; if 1 then y2=w; else y2='abcdefgh'; l2=vlength(y2); put 'P4 ' l2=;
  y3='abcdefgh'; length w3 $2; y3=w3; l3=vlength(y3); put 'P5 ' l3=;
run;
