/* STAT-NAMERANGE-001: ARRAY q{*} over a name range list and PUT (range) (=),
 * both resolved at their statement (a variable defined later is not a
 * member), plus arithmetic shapes that look like ranges but are not.
 * Expected = SAS 9.4 run of this exact program (whitespace-tokenized).
 * Invented data.
 */
options nodate nonumber nocenter;
data _null_; file print; x=1; a=5; y=2; put 'V02 ' (x--y) (=); run;
data _null_; file print; x=1; c='k'; y=2; put 'V04 ' (x-character-y) (=); run;
data _null_; file print; x=1; y=2; put 'V05 ' (x--y) (=); a=7; run;
data _null_; file print; x=1; y=2; array q{*} x--y; a=3; n=dim(q); put 'V07 ' n=; run;
data _null_; file print; x=1; c='k'; y=2; array q{*} x-numeric-y; n=dim(q); put 'V08 ' n= q{2}=; run;
data _null_; file print; x=1; c='k'; y=2; array q{*} $ x-character-y; n=dim(q); put 'V10 ' n= q{1}=; run;
data _null_; file print; x=5; y=2; numeric=1; character=1; d=x--y; e=x-numeric-y; f=x-character-y; g=-x--y; h=(x)--y; i=x--(y); j=x - - y; put 'V36 ' d= e= f= g= h= i= j=; run;
data _null_; file print; x=5; y=2; b=1; if x--y then put 'V37 if'; z=sum(x--y, 1); w=max(of x--y); v=b max x--y; u=b min x--y; put 'V38 ' z= w= v= u=; run;
