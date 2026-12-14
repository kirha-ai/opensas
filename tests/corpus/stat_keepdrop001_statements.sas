/* STAT-KEEPDROP-001: KEEP, DROP and RENAME statements naming the same
 * variables. Every result and log line comes from SAS 9.4 runs:
 * DROP applies before KEEP in either order, so a literal KEEP name a DROP
 * removes "has never been referenced" (once per distinct name, in the KEEP
 * spelling); special lists, name ranges, numbered ranges and pfx: in KEEP are
 * silent; a RENAME of a variable the output does not carry warns once per pair.
 * opensas prints the SAS message without its final period. Invented data.
 */
data src; x=1; a=2; y=3; run;
data c01; x=1; a=2; y=3; keep x a y; drop a; run;
data c02; x=1; a=2; y=3; drop a; keep x a y; run;
data c03; x=1; a=2; y=3; keep x y; drop a; run;
data c04; x=1; a=2; y=3; keep x; drop x; run;
data c05; x=1; a=2; y=3; keep x a y; drop a; rename a=b; run;
data c06; x=1; a=2; y=3; keep x a y; rename a=b; run;
data c07; x=1; a=2; y=3; keep x b; rename a=b; run;
data c11; x=1; a=2; y=3; keep _numeric_; drop a; run;
data c12; x=1; a=2; y=3; keep x--y; drop a; run;
data c13; x=1; a=2; y=3; keep x a y; drop a y; run;
data c14; x=1; a=2; y=3; drop a; rename a=b; run;
data c38; x=1; a=2; y=3; keep x; keep y; drop y; run;
data c39; x=1; a=2; y=3; drop _all_; keep x; run;
data c40; x=1; a=2; y=3; keep x a y; drop a: ; run;
data q01; x=1; a=2; y=3; keep x a a y; drop a; run;
data q02; x=1; a=2; y=3; drop a; rename a=b a=c; run;
data q03; x=1; a=2; y=3; keep X A y; drop a; run;
data q06; x=1; a=2; y=3; keep x--y; drop x; run;
data q07; x=1; a=2; y=3; keep _all_; drop a; run;
data q08; x=1; a=2; y=3; keep a:; drop a; run;
data q09; x1=1; x2=2; x3=3; keep x1-x3; drop x2; run;
data q10; x=1; a=2; y=3; keep x a y; drop _numeric_; run;
data r02; set src end=e; drop e; run;
data r05; set src end=e; keep x e; run;
data r06; set src end=e; rename e=z; run;
data _null_; file print; set c01; put "c01 " x= a= b= y=; run;
data _null_; file print; set c02; put "c02 " x= a= b= y=; run;
data _null_; file print; set c03; put "c03 " x= a= b= y=; run;
data _null_; file print; set c04; put "c04 " x= a= b= y=; run;
data _null_; file print; set c05; put "c05 " x= a= b= y=; run;
data _null_; file print; set c06; put "c06 " x= a= b= y=; run;
data _null_; file print; set c07; put "c07 " x= a= b= y=; run;
data _null_; file print; set c11; put "c11 " x= a= b= y=; run;
data _null_; file print; set c12; put "c12 " x= a= b= y=; run;
data _null_; file print; set c13; put "c13 " x= a= b= y=; run;
data _null_; file print; set c14; put "c14 " x= a= b= y=; run;
data _null_; file print; set c38; put "c38 " x= a= b= y=; run;
data _null_; file print; set c39; put "c39 " x= a= b= y=; run;
data _null_; file print; set c40; put "c40 " x= a= b= y=; run;
data _null_; file print; set q01; put "q01 " x= a= b= y=; run;
data _null_; file print; set q02; put "q02 " x= a= b= y=; run;
data _null_; file print; set q03; put "q03 " x= a= b= y=; run;
data _null_; file print; set q06; put "q06 " x= a= b= y=; run;
data _null_; file print; set q07; put "q07 " x= a= b= y=; run;
data _null_; file print; set q08; put "q08 " x= a= b= y=; run;
data _null_; file print; set q10; put "q10 " x= a= b= y=; run;
data _null_; file print; set r02; put "r02 " x= a= b= y=; run;
data _null_; file print; set r05; put "r05 " x= a= b= y=; run;
data _null_; file print; set r06; put "r06 " x= a= b= y=; run;
data _null_; file print; set q09; put "q09 " x1= x2= x3=; run;
