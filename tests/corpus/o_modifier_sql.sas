/* GAP-findwrest: the o modifier in PROC SQL and in CALL SCAN. SAS 9.4 (SAS
   Studio): a call site that carries o keeps its character list and modifiers
   for the whole SQL statement, so every row below shows the values of the
   first row (r1=2 r2=2 r3=3 w=1 r4=2 z=bcbc; COUNT keeps nothing, r5=0 here
   because c is 8 wide), in the select list, a WHERE, a summary function, a
   CASE, a join and a correlated subquery alike. CALL SCAN with o gives pos=3
   len=5 on all three calls; without o 3/5, 5/3, 7/1. */
data t; input c $ d $; datalines;
a ,
b :
c .
;
proc sql;
 select c, findc('xaybzc',c,'o') as r1, countc('aabbbc',c,'o') as r2, findw('a b c','b',c,'o') as r3,
        scan('1a2b3c4',1,c,'o') as w, countw('1a2b3c4',c,'o') as r4, compress('abcabc',c,'o') as z,
        count('aabbbc',c,'o') as r5 from t;
 select c, findc('xaybzc',c,'o') as r1 from t where countc('aabbbc',c,'o')=2 order by c desc;
 select c, sum(findc('xaybzc',c,'o')) as s from t group by c;
 create table u as select c, findc('xaybzc',c,'o') as r1, case when findc('xaybzc',c,'o')=2 then 'y' else 'n' end as f from t;
 select a.c, findc('xaybzc',b.c,'o') as r1 from t a, t b where a.c=b.c;
 select c, (select max(findc('xaybzc',x.c,'o')) from t x where x.c=t.c) as r1 from t;
quit;
data _null_; set u; put 'S1 ' c= r1= f=; run;
data _null_;
 length d $1 w $20;
 do i=1 to 3;
   d=substr(',; ',i,1);
   call scan('a,b;c d',2,pos,len,d,'o'); put 'S2 ' i= pos= len=;
   call scan('a,b;c d',2,pos,len,d); put 'S2b ' i= pos= len=;
 end;
run;
