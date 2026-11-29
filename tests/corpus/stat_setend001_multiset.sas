/* STAT-SETEND-001: END= on two or more SET / MERGE / UPDATE statements in one
   DATA step. Every statement keeps its OWN END= flag (0 until its own last
   read; a never-executed statement leaves it 0), the step stops when ANY
   executed SET runs out, and a repeated END= name is written by whichever
   statement read last. Expected lines are the real SAS 9.4 PUT output of this
   program (invented data). */
data one; input x @@; datalines;
1 2 3
;
data two; input y @@; datalines;
10 20
;
data a; input id v @@; datalines;
1 5 2 6
;
data b; input id w @@; datalines;
1 7 2 8 3 9
;
data c1; set one end=last; if 0 then set two end=last2; if last then put 'C1 LAST BLOCK RAN ' x= last2=; run;
data _null_; if _n_=1 then set two end=e2; set one end=e1; put 'C2 ' _n_= x= y= e1= e2=; run;
data c3; set one end=e1; set two end=e2; put 'C3 ' _n_= x= y= e1= e2=; run;
data c4; set two end=e2; set one end=e1; put 'C4 ' _n_= x= y= e1= e2=; run;
data _null_; set one end=e; set two end=e; put 'C5 ' _n_= x= y= e=; run;
data _null_; set one end=e1; set one end=e2; put 'C8 ' _n_= x= e1= e2=; run;
data _null_; set one end=e1; if 0 then set one end=e1b; put 'C10 ' _n_= e1= e1b=; run;
data _null_; merge a(in=ia) b(in=ib) end=me; by id; set one end=se; put 'C11 ' _n_= id= x= ia= ib= me= se=; run;
data _null_; set one end=se; update a b end=ue; by id; put 'C12 ' _n_= id= v= w= x= se= ue=; run;
data c13; set one(keep=x) end=e1; set one(rename=(x=x2)) end=e2; if e1 then put 'C13 ' x= x2= e1= e2=; run;
data _null_; set one end=e1; if 0 then set two end=e1; put 'C14 ' _n_= x= e1=; run;
data c15; set a end=last; by id; if 0 then set b end=lastb; if last then put 'C15 LAST ' id= first.id= last.id= lastb=; run;
data _null_; set c3 nobs=n3; put 'C16 ' n3=; stop; run;
data _null_; set c4 end=z; if z then put 'C17 ' x= y= z=; run;
data _null_; set one end=e1; if _n_=2 then do; set two end=e2; end; put 'D2 ' _n_= x= y= e1= e2=; run;
data _null_; set one end=e1; set two(where=(y>10)) end=e2; put 'D4 ' _n_= x= y= e1= e2=; run;
data _null_; set one two end=e; if 0 then set one end=f; put 'D5 ' _n_= x= y= e= f=; run;
data _null_; set one two end=e1; set one end=e2; put 'D6 ' _n_= x= y= e1= e2=; run;
data _null_; set one end=e1; p=1; set two point=p; put 'D7 ' _n_= x= y= e1=; run;
data _null_; set one end=e1; if e1 then set two end=e2; put 'D8 ' _n_= x= y= e1= e2=; run;
