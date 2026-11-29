/* STAT-NAMERANGE-001: name range lists (a--b, a-numeric-b, a-character-b)
 * in function OF lists, CALL MISSING and the KEEP/DROP statements, in order
 * of definition. Expected listing = SAS 9.4 run of this exact program.
 * Invented data. OF lists see only the variables defined before their
 * statement; KEEP/DROP statements see the step's final order (y defined
 * after the KEEP statement is still in x--y).
 */
options nodate nonumber nocenter;
data _null_; file print; x=1; a=1; y=2; s=sum(of x--y); put 'T01 ' s=; run;
data _null_; file print; x='p'; a='q'; y='r'; s=cats(of x--y); put 'T02 ' s=; run;
data _null_; file print; x=1; c='q'; y=2; s=sum(of x-numeric-y); t=cats(of x-character-y); put 'T03 ' s= t=; run;
data _null_; file print; x=1; y=2; s=sum(of x--y); z=3; put 'T04 ' s=; run;
data _null_; file print; x=1; s=sum(of x--x); put 'T05 ' s=; run;
data _null_; file print; length y 8; x=1; a=4; s=sum(of y--a); put 'T06 ' s=; run;
data _null_; file print; x=1; a=1; y=2; call missing(of x--y); put 'T07 ' x= a= y=; run;
data _null_; file print; x=1; a=1; y=2; s=sum(of x -- y); u=sum(of x- -y, a); put 'T08 ' s= u=; run;
data _null_; file print; x=3; a=1; y=2; s=max(of x--a, y); m=mean(of a--y); put 'T09 ' s= m=; run;
data one; x=1; a=5; c='k'; y=2; z=9; run;
data k1; set one; keep a--y; run;
data _null_; file print; set k1; put 'T10 ' (_all_) (=); run;
data k2; set one; drop a--y; run;
data _null_; file print; set k2; put 'T11 ' (_all_) (=); run;
data k3; x=1; keep x--y; a=1; y=2; z=3; run;
data _null_; file print; set k3; put 'T12 ' (_all_) (=); run;
data k4; set one; keep a-numeric-z; run;
data _null_; file print; set k4; put 'T13 ' (_all_) (=); run;
data k5; set one; drop x-character-z; run;
data _null_; file print; set k5; put 'T14 ' (_all_) (=); run;
data k6; set one; keep a--c y--z; run;
data _null_; file print; set k6; put 'T15 ' (_all_) (=); run;
data k7; set one; keep a--q; run;
data _null_; file print; set k7; put 'T16 ' (_all_) (=); run;
data k8; set one; keep y--a; run;
data _null_; file print; set k8; put 'T17 ' (_all_) (=); run;
